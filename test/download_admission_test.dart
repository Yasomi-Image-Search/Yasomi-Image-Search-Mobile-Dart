import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/download_locations.dart';

import 'media_context_menu_test.dart' show rightClick;
import 'widget_test.dart' show FakeEngine, PendingDownloadEngine;

Json downloadable() => {
  'provider': 'artic',
  'id': 'admission',
  'title': 'Context fixture',
  'source_url': 'https://www.artic.edu/artworks/admission',
  'original_url': 'https://images.example.org/admission.png',
  'format': 'png',
  'license': 'CC0',
  'download_allowed': true,
};

Future<dynamic> appFor(
  WidgetTester tester,
  PendingDownloadEngine engine, {
  String? historyStatus,
}) async {
  SharedPreferences.setMockInitialValues({
    'downloadDirectory': Directory.systemTemp.path,
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(engine)],
      child: const YasomiApp(),
    ),
  );
  await tester.pumpAndSettle();
  final dynamic app = tester.state(find.byType(YasomiApp));
  if (historyStatus != null) {
    app.setState(() {
      app.downloads.addAll(
        List<Json>.generate(
          200,
          (i) => {
            'id': 'existing-$i',
            'filename': 'existing-$i.png',
            'status': historyStatus,
            'media': downloadable(),
            'bytes': 1,
          },
        ),
      );
    });
    await app.save();
  }
  return app;
}

Future<void> showQueueViewer(
  WidgetTester tester,
  dynamic app,
  PendingDownloadEngine engine,
  Json item,
) async {
  unawaited(
    Navigator.of(tester.element(find.byType(NavigationBar))).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MediaViewer(
          item: item,
          enqueue: (media) => app.queueDownload(media, engine) as Future<bool>,
          downloadError: () => app.storageError as String?,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final rejection in ['template', 'metadata', 'directory']) {
    testWidgets(
      '$rejection rejection does not evict terminal download history',
      (tester) async {
        final engine = PendingDownloadEngine();
        final dynamic app = await appFor(
          tester,
          engine,
          historyStatus: 'Complete',
        );
        final before = jsonEncode(app.downloads);
        final preferences = await SharedPreferences.getInstance();
        final stored = preferences.getString('downloads');
        var item = downloadable();
        if (rejection == 'template') {
          app.filenameTemplate = '../{id}';
        } else if (rejection == 'directory') {
          app.downloadDirectory = 'relative-directory';
        } else {
          item = {
            ...item,
            'description': 'x' * 65536,
            'attribution': 'x' * 65536,
          };
        }
        expect(
          await (app.queueDownload(item, engine) as Future<bool>),
          isFalse,
        );
        await tester.pumpAndSettle();
        expect(jsonEncode(app.downloads), before);
        expect(preferences.getString('downloads'), stored);
        expect(engine.jobs, isEmpty);
        expect(
          app.storageError,
          contains(
            rejection == 'template'
                ? 'filename template'
                : rejection == 'directory'
                ? 'absolute download directory'
                : '128 KiB',
          ),
        );
      },
    );
  }

  testWidgets(
    'viewer reports a real full-queue rejection without claiming acceptance',
    (tester) async {
      final engine = PendingDownloadEngine();
      final dynamic app = await appFor(tester, engine, historyStatus: 'Queued');
      final before = jsonEncode(app.downloads);
      await showQueueViewer(tester, app, engine, downloadable());
      await tester.ensureVisible(find.text('Download'));
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Download queue is full'), findsOneWidget);
      expect(find.text('Added to download queue.'), findsNothing);
      expect(jsonEncode(app.downloads), before);
      expect(engine.jobs, isEmpty);
    },
  );

  testWidgets(
    'viewer acknowledges only an inserted job and retains its prepared directory',
    (tester) async {
      final engine = PendingDownloadEngine();
      final dynamic app = await appFor(tester, engine);
      await showQueueViewer(tester, app, engine, downloadable());
      await tester.ensureVisible(find.text('Download'));
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(find.text('Added to download queue.'), findsOneWidget);
      expect(app.downloads, hasLength(1));
      expect(engine.jobs, hasLength(1));
      expect(
        (app.downloads as List).single['directory'],
        providerDownloadDirectory(Directory.systemTemp.path, 'artic'),
      );
      engine.jobs.values.single.complete({
        'path': '/fixture/accepted.png',
        'bytes': 1,
        'sha256': 'a' * 64,
      });
      await tester.pumpAndSettle();
      expect((app.downloads as List).single['status'], 'Complete');
    },
  );

  testWidgets(
    'viewer disables repeated preparation and explains a rejected admission',
    (tester) async {
      final pending = Completer<bool>();
      var calls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: MaterialApp(
            home: MediaViewer(
              item: downloadable(),
              enqueue: (_) {
                calls++;
                return pending.future;
              },
              downloadError: () => 'Fixture admission rejected.',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pump();
      expect(calls, 1);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Preparing download…'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Added to download queue.'), findsNothing);
      pending.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('Fixture admission rejected.'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    },
  );

  testWidgets(
    'media menu surfaces rejected admission rather than a success claim',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: MaterialApp(
            home: Scaffold(
              body: MediaGrid(
                items: [downloadable()],
                saved: const {},
                favorite: (_) {},
                enqueue: (_) async => false,
                downloadError: () => 'Fixture admission rejected.',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await rightClick(tester);
      await tester.tap(find.text('Download image'));
      await tester.pumpAndSettle();
      expect(find.text('Fixture admission rejected.'), findsOneWidget);
      expect(find.text('Added to download queue.'), findsNothing);
    },
  );
}
