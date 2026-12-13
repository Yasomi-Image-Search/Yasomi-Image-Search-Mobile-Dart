import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/download_locations.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'download_admission_test.dart' show appFor, downloadable;
import 'widget_test.dart' show PendingDownloadEngine;

void main() {
  test(
    'provider directories stay one safe component below the configured root',
    () {
      final root = Directory.systemTemp;
      for (final provider in ['openverse', 'wikimedia', 'artic', 'met']) {
        final result = Directory(
          providerDownloadDirectory(root.path, provider),
        );
        expect(result.parent.path, root.path);
        expect(
          result.uri.pathSegments.where((part) => part.isNotEmpty).last,
          provider,
        );
      }
      for (final provider in [
        null,
        '../outside',
        '.',
        'a/b',
        r'a\b',
        'con',
        'com1',
        'A',
        'x' * 65,
      ]) {
        expect(
          () => providerDownloadDirectory(root.path, provider),
          throwsFormatException,
        );
      }
      expect(
        () => providerDownloadDirectory('relative-root', 'artic'),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'queued jobs retain separate provider folders after the configured root changes',
    (tester) async {
      final engine = PendingDownloadEngine();
      final dynamic app = await appFor(tester, engine);
      final firstRoot = Directory.systemTemp.path;
      expect(await app.queueDownload(downloadable(), engine), isTrue);
      final first = (app.downloads as List).single as Json;
      final secondRoot = Directory.fromUri(
        Directory.systemTemp.uri.resolve('other-root'),
      ).path;
      app.downloadDirectory = secondRoot;
      expect(
        await app.queueDownload({
          ...downloadable(),
          'provider': 'met',
          'id': 'second',
        }, engine),
        isTrue,
      );
      await tester.pumpAndSettle();
      final second = (app.downloads as List).first as Json;
      expect(first['directory'], providerDownloadDirectory(firstRoot, 'artic'));
      expect(second['directory'], providerDownloadDirectory(secondRoot, 'met'));
      expect(engine.roots.first, first['directory']);
      expect(engine.roots.last, second['directory']);
      for (final entry in engine.jobs.entries) {
        entry.value.complete({
          'path': '/fixture/complete.png',
          'bytes': 1,
          'sha256': '0' * 64,
        });
      }
      await tester.pumpAndSettle();
      expect(
        (app.downloads as List).every((job) => job['status'] == 'Complete'),
        isTrue,
      );
    },
  );
}
