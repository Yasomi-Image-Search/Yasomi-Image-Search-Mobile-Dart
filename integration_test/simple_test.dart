import 'package:flutter/widgets.dart';

import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yasomi_mobile/src/credentials.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/library_snapshot.dart';
import 'package:yasomi_mobile/src/rust/api/simple.dart' as native;
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/website_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native engine loads and returns the registered provider catalog',
    (tester) async {
      SharedPreferences.setPrefix(
        'yasomi_ci_native_${DateTime.now().microsecondsSinceEpoch}.',
      );
      await NativeEngine.initialize();
      final idnSource = 'https://bücher.example/艺术';
      expect(publicHttps(idnSource)?.host, 'xn--bcher-kva.example');
      final idnSnapshot = publicLibrarySnapshot({
        'version': 1,
        'favorites': [
          {
            'provider': 'artic',
            'id': 'idn-legacy',
            'title': 'Legacy IDN source',
            'source_url': idnSource,
            'author_url': idnSource,
            'metadata': {'artist_source_url': idnSource},
          },
        ],
      });
      expect(
        (idnSnapshot['favorites'] as List).single['source_url'],
        idnSource,
      );
      expect(
        (idnSnapshot['favorites'] as List)
            .single['metadata']['artist_source_url'],
        idnSource,
      );
      for (final host in [
        '127.1',
        '0177.1',
        '0x7f.1',
        '１２７.１',
        '１２７。１',
        '①②⑦.①',
        '𝟙𝟚𝟟.𝟙',
      ]) {
        expect(publicHttps('https://$host/'), isNull);
      }
      final providers = await NativeEngine().providers();
      expect(providers.length, greaterThanOrEqualTo(30));
      expect(providers.any((p) => p['id'] == 'pinterest'), true);
      Json media(String provider, String id, int? width) => {
        'id': id,
        'provider': provider,
        'title': 'Native filter fixture',
        'source_url': 'https://www.artic.edu/artworks/$id',
        'description': null,
        'author': 'Reported creator',
        'author_url': null,
        'preview_url': null,
        'original_url': 'https://images.example.org/shared.jpg',
        'width': width,
        'height': width == null ? null : 800,
        'format': 'jpg',
        'media_type': 'image',
        'file_size': null,
        'tags': [],
        'rating': 'safe',
        'published_at': null,
        'license': 'CC0',
        'attribution': 'Preserve every source',
        'download_allowed': false,
        'metadata': {},
      };
      final nativeFiltered = await NativeEngine().present(
        [media('artic', '1', 1200), media('wikimedia', '2', null)],
        '',
        'newest_reported_date',
        [],
        filters: {'min_width': 1000},
      );
      expect(nativeFiltered.length, 1);
      expect((nativeFiltered.single['sources'] as List).length, 2);
      expect(nativeFiltered.single['matching_source_keys'], ['artic:1']);
      expect(
        (nativeFiltered.single['representative'] as Json)['provider'],
        'artic',
      );
      expect(
        await NativeEngine().present(
          [media('artic', '1', 1200)],
          '',
          'balanced',
          [],
          filters: {'published_from': '2024-01-01'},
        ),
        isEmpty,
      );
      final cancelRoot = await getApplicationDocumentsDirectory();
      final cancelId = 'native-cancel-${DateTime.now().microsecondsSinceEpoch}';
      final cancelledFile = File('${cancelRoot.path}/$cancelId.jpg');
      native.registerDownloadJob(jobId: cancelId);
      expect(native.cancelDownload(jobId: cancelId), true);
      await expectLater(
        native.downloadJson(
          media: jsonEncode(media('artic', 'cancel-fixture', 1200)),
          directory: cancelRoot.path,
          filename: '$cancelId.jpg',
          jobId: cancelId,
        ),
        throwsA(contains('download cancelled')),
      );
      expect(await cancelledFile.exists(), false);
      expect(providers.where((p) => p['search'] == true).length, 13);
      expect(
        providers
            .where((p) => p['aggregation'] == 'indexed_subset')
            .map((p) => p['id']),
        unorderedEquals(['flickr', 'smithsonian']),
      );
      expect(
        providers.any((p) => p['id'] == 'lemmy' && p['search'] == true),
        isTrue,
      );
      await expectLater(
        NativeEngine().mediaBytes('https://192.88.99.2/reserved.jpg'),
        throwsA(contains('non-public IP address')),
      );
      if (const bool.fromEnvironment('YASOMI_SECURE_STORAGE_TEST')) {
        final store = const CredentialStore();
        final identity = DateTime.now().microsecondsSinceEpoch
            .toRadixString(16)
            .padLeft(64, '0');
        final key = 'pinterest:$identity';
        final secret =
            'temporary-roundtrip-${DateTime.now().microsecondsSinceEpoch}';
        try {
          await store.write(key: key, value: secret);
          expect(await store.read(key: key) == secret, isTrue);
        } finally {
          await store.delete(key: key);
        }
        String? remaining;
        try {
          remaining = await store.read(key: key);
        } catch (error) {
          expect(error.toString(), contains('secure credential unavailable'));
        }
        expect(remaining == null, isTrue);
      }
      await expectLater(
        NativeEngine().mediaBytes('https://127.0.0.1/private'),
        throwsA(contains('non-public IP address')),
      );

      final idnRecord = (idnSnapshot['favorites'] as List).single as Json;
      final idnPreferences = await SharedPreferences.getInstance();
      await idnPreferences.setStringList('favorites', [jsonEncode(idnRecord)]);
      final screenshot = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: screenshot,
          child: const ProviderScope(child: YasomiApp()),
        ),
      );
      await tester.pumpAndSettle();
      final dynamic state = tester.state(find.byType(YasomiApp));
      expect(state.favorites['artic:idn-legacy']['source_url'], idnSource);
      final idnBackupRoot = await Directory.systemTemp.createTemp(
        'yasomi-idn-native-',
      );
      try {
        final backup =
            await state.exportLibrary(destination: idnBackupRoot) as String;
        state.favorite(idnRecord);
        await state.save();
        expect(state.favorites, isEmpty);
        await state.importLibrary(backup, engine: NativeEngine());
        expect(state.favorites['artic:idn-legacy']['source_url'], idnSource);
        expect(state.favorites['artic:idn-legacy']['author_url'], idnSource);
        expect(
          state.favorites['artic:idn-legacy']['metadata']['artist_source_url'],
          idnSource,
        );
      } finally {
        await idnBackupRoot.delete(recursive: true);
      }
      await tester.pumpAndSettle();
      expect(find.text('Hybrid Search'), findsOneWidget);
      await capture(screenshot, 'home');
      expect(find.text('Tumblr'), findsNothing);
      await tester.tap(find.textContaining('Show website-only sources'));
      await tester.pumpAndSettle();
      final pinterest = find.text('Pinterest').hitTestable();
      await tester.scrollUntilVisible(
        pinterest,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(pinterest);
      await tester.pumpAndSettle();
      expect(find.text('Search Pinterest'), findsOneWidget);
      expect(find.byType(EditableText), findsOneWidget);
      if (await canShowWebsite()) {
        // A stable public page proves the embedded view without automating Pinterest.
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        navigator.push(
          PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => WebsitePage(
              title: 'Example',
              uri: Uri.parse('https://example.com/'),
            ),
          ),
        );
        final loaded = find.byKey(const Key('website-ready'));
        for (var i = 0; i < 300 && loaded.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(loaded, findsOneWidget);
        expect(find.text('Example · example.com'), findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
        await capture(screenshot, 'website');
        await tester.tap(find.byTooltip('Close Example'));
        await tester.pumpAndSettle();
        expect(find.byType(WebsitePage), findsNothing);
        expect(find.text('Search Pinterest'), findsOneWidget);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      expect(find.text('Your collections'), findsOneWidget);
      await capture(screenshot, 'collections');
      if (Platform.isAndroid &&
          const bool.fromEnvironment('YASOMI_CAPTURE_SCREENSHOTS')) {
        await Future<void>.delayed(const Duration(seconds: 8));
      }
    },
  );
}

Future<void> capture(GlobalKey key, String name) async {
  if (!const bool.fromEnvironment('YASOMI_CAPTURE_SCREENSHOTS')) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final root = Platform.isAndroid
        ? await getApplicationDocumentsDirectory()
        : Directory('docs/screenshots');
    await root.create(recursive: true);
    await File('${root.path}/${Platform.operatingSystem}-$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}
