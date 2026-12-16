import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:io';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/media.dart';

class PendingMediaEngine extends Engine {
  String? requested;
  final cancelled = <String>[];
  @override
  Future<List<Json>> providers() async => [];
  @override
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  }) async => {};
  @override
  Future<Uint8List> mediaBytes(
    String url, {
    String provider = 'openverse',
    String? requestId,
  }) {
    requested = requestId;
    return Completer<Uint8List>().future;
  }

  @override
  Future<void> cancelMedia(String requestId) async {
    cancelled.add(requestId);
  }
}

void main() {
  testWidgets(
    'sampling uses a decoded static preview and sends only a tiny pixel grid',
    (tester) async {
      final bytes = File('assets/yasomi-mark.png').readAsBytesSync();
      PreviewSample? sample;
      Widget show(ValueChanged<PreviewSample>? onSample) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 240,
            height: 160,
            child: BoundedMedia(
              bytes: bytes,
              size: 120,
              fit: BoxFit.contain,
              onPreviewSample: onSample,
            ),
          ),
        ),
      );
      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 40 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(ready(), true);
      }

      await tester.pumpWidget(show(null));
      await waitFor(() => find.byType(RawImage).evaluate().isNotEmpty);
      final displayed = tester.widget<RawImage>(find.byType(RawImage)).image!;
      await tester.pumpWidget(show((value) => sample = value));
      await waitFor(() => sample != null);
      expect(sample!.$1, displayed.width);
      expect(sample!.$2, displayed.height);
      expect(sample!.$3.length, 288);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image,
        same(displayed),
      );
      await tester.pumpWidget(const SizedBox());
      expect(decodeBudget.active, 0);
    },
  );
  testWidgets(
    'grid GIF playback has two players and reduced motion releases both',
    (tester) async {
      final bytes = File('test/fixtures/two-frame.gif').readAsBytesSync();
      Widget show(bool reduced) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            disableAnimations: reduced,
          ),
          child: Row(
            children: List.generate(
              3,
              (i) => Expanded(
                child: SizedBox(
                  height: 160,
                  child: BoundedMedia(
                    key: ValueKey(i),
                    bytes: bytes,
                    size: 120,
                    fit: BoxFit.contain,
                    animatePreview: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(show(false));
      for (
        var i = 0;
        i < 30 && find.byType(RawImage).evaluate().length < 3;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.byType(RawImage), findsNWidgets(3));
      expect(previewPlaybackBudget.active, 2);
      final first = tester.widget<RawImage>(find.byType(RawImage).first).image;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(
        tester.widget<RawImage>(find.byType(RawImage).first).image,
        isNot(same(first)),
      );
      await tester.pumpWidget(show(true));
      await tester.pump();
      expect(previewPlaybackBudget.active, 0);
      expect(find.byType(RawImage), findsNWidgets(3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(decodeBudget.active, 0);
      expect(decodeBudget.waiting, 0);
      expect(previewPlaybackBudget.active, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'memory pressure cancels a queued real preview and explicit reload decodes a frame',
    (tester) async {
      final release = Completer<void>();
      final active = [
        decodeBudget.run(() => release.future),
        decodeBudget.run(() => release.future),
      ];
      final bytes = File('test/fixtures/two-frame.gif').readAsBytesSync();
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 240,
            height: 160,
            child: BoundedMedia(
              bytes: bytes,
              size: 120,
              fit: BoxFit.contain,
              showPlaybackControls: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(decodeBudget.active, 2);
      expect(decodeBudget.waiting, 1);
      tester.binding.handleMemoryPressure();
      await tester.pump();
      expect(decodeBudget.waiting, 0);
      expect(find.text('Load preview'), findsOneWidget);
      release.complete();
      await Future.wait(active);
      await tester.pump();
      // Pressure suspension prevents capacity notifications from immediately reloading.
      expect(find.byType(RawImage), findsNothing);
      await tester.tap(find.text('Load preview'));
      await tester.pump();
      for (var i = 0; i < 30 && find.byType(RawImage).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(find.text('Play animation'), findsOneWidget);
      tester.binding.handleMemoryPressure();
      await tester.pump();
      expect(find.text('Reload animation'), findsOneWidget);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(decodeBudget.active, 0);
      expect(decodeBudget.waiting, 0);
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'backup whitelist keeps reported public provenance and removes secrets',
    () {
      final metadata = publicRecordMetadata({
        'artwork_date': '19th century',
        'creation_date': '1969-07-20',
        'publisher_center': 'NASA JSC',
        'license_url': 'https://creativecommons.org/publicdomain/zero/1.0/',
        'artist_source_url': 'javascript:alert(1)',
        'additional_images': [
          'https://images.example.org/1.jpg',
          'http://127.0.0.1/private',
        ],
        'access_token': 'private-secret',
        'session': {'refresh_token': 'private'},
      });
      expect(metadata['artwork_date'], '19th century');
      expect(metadata['publisher_center'], 'NASA JSC');
      expect(metadata['additional_images'], [
        'https://images.example.org/1.jpg',
      ]);
      expect(metadata.containsKey('artist_source_url'), false);
      expect(metadata.containsKey('access_token'), false);
      expect(metadata.containsKey('session'), false);
    },
  );
  testWidgets('grid sizing visibly changes card width', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final items = List<Json>.generate(
      4,
      (i) => {
        'provider': 'artic',
        'id': '$i',
        'title': 'Work $i',
        'source_url': 'https://www.artic.edu/artworks/$i',
      },
    );
    Future<void> show(int width) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaGrid(
              items: items,
              favorite: (_) {},
              saved: const {},
              cardWidth: width,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(160);
    final compact = tester.getSize(find.byType(Card).first).width;
    await show(480);
    expect(
      tester.getSize(find.byType(Card).first).width,
      greaterThan(compact * 2),
    );
  });
  test(
    'disposing an offscreen media provider cancels its native request',
    () async {
      final engine = PendingMediaEngine();
      final container = ProviderContainer(
        overrides: [engineProvider.overrideWithValue(engine)],
      );
      final subscription = container.listen(
        mediaProvider(('openverse', 'https://example.com/preview.jpg')),
        (_, _) {},
      );
      await container.pump();
      expect(engine.requested, isNotNull);
      subscription.close();
      await container.pump();
      expect(engine.cancelled, [engine.requested]);
      container.dispose();
    },
  );
  test('a permitted source bookmark does not imply download permission', () {
    final item = <String, dynamic>{
      'provider': 'safebooru',
      'id': '123',
      'title': 'Image',
      'source_url': 'https://safebooru.org/index.php?page=post&id=123',
      'download_allowed': false,
    };
    expect(permittedLibraryMedia(item), isTrue);
    expect(permittedLibraryMedia({...item, 'provider': 'giphy'}), isFalse);
    expect(permittedLibraryMedia({...item, 'provider': 'pinterest'}), isFalse);
    expect(permittedLibraryMedia({...item, 'provider': 'klipy'}), isFalse);
    expect(permittedLibraryMedia({...item, 'provider': 'unknown'}), isFalse);
  });
  test(
    'backup records omit private sources and provider-specific payloads',
    () {
      final public = <String, dynamic>{
        'provider': 'artic',
        'id': '1',
        'title': 'Public',
        'source_url': 'https://www.artic.edu/artworks/1',
        'metadata': {'access_token': 'private-secret'},
        '_sources': [
          {
            'provider': 'pinterest',
            'id': 'private-pin',
            'title': 'Private',
            'source_url': 'https://www.pinterest.com/pin/private-pin/',
          },
        ],
      };
      final backup = jsonEncode(publicLibraryRecord(public));
      expect(backup, isNot(contains('private-secret')));
      expect(backup, isNot(contains('private-pin')));
      final imported = publicLibraryRecord(jsonDecode(backup) as Json);
      expect(imported, isNotNull);
      expect(imported!['_sources'], isEmpty);
      expect(publicLibraryRecord({...public, 'provider': 'pinterest'}), isNull);
    },
  );
  testWidgets(
    'viewer keyboard navigation and fullscreen keep result identity',
    (tester) async {
      final items = <Json>[
        {
          'provider': 'artic',
          'id': '1',
          'title': 'First',
          'source_url': 'https://www.artic.edu/artworks/1',
        },
        {
          'provider': 'artic',
          'id': '2',
          'title': 'Second',
          'source_url': 'https://www.artic.edu/artworks/2',
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: MediaViewer(item: items.first, gallery: items),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
      expect(find.text('Second'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
    },
  );
  testWidgets('animated GIF has explicit play pause and releases timers', (
    tester,
  ) async {
    // A generated two-frame 1x1 GIF: deterministic codec fixture, not provider media.
    final bytes = File('test/fixtures/two-frame.gif').readAsBytesSync();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 240,
            height: 160,
            child: BoundedMedia(
              bytes: bytes,
              size: 120,
              fit: BoxFit.contain,
              showPlaybackControls: true,
            ),
          ),
        ),
      ),
    );
    for (
      var i = 0;
      i < 20 && find.text('Play animation').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('Play animation'), findsOneWidget);
    await tester.tap(find.text('Play animation'));
    await tester.pump();
    expect(find.text('Pause animation'), findsOneWidget);
    await tester.tap(find.text('Pause animation'));
    await tester.pump();
    expect(find.text('Play animation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
  testWidgets('total source canvas budget disables large aggregate animation', (
    tester,
  ) async {
    final bytes = File('test/fixtures/canvas-budget.gif').readAsBytesSync();
    await tester.pumpWidget(
      MaterialApp(
        home: BoundedMedia(
          bytes: bytes,
          size: 120,
          fit: BoxFit.contain,
          showPlaybackControls: true,
        ),
      ),
    );
    for (
      var i = 0;
      i < 30 &&
          find.text('Animation exceeds playback limits').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('Animation exceeds playback limits'), findsOneWidget);
    expect(find.text('Play animation'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('oversized encoded payload is rejected before decoding', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BoundedMedia(
          bytes: Uint8List(12 * 1024 * 1024 + 1),
          size: 120,
          fit: BoxFit.contain,
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('Media rejected by decoding limits'), findsOneWidget);
  });
}
