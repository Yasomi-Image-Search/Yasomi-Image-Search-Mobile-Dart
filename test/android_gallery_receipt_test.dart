import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/download_exports.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'library_snapshot_test.dart' show media;
import 'widget_test.dart' show FakeEngine;

void main() {
  for (final clearHistory in [false, true]) {
    testWidgets(
      'gallery completion after leaving Downloads ${clearHistory ? 'does not restore cleared history' : 'retains its receipt'}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final completion = Completer<Json>();
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(AndroidDownloadExports.channel, (
          call,
        ) async {
          expect(call.method, 'saveGallery');
          return completion.future;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            AndroidDownloadExports.channel,
            null,
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [engineProvider.overrideWithValue(FakeEngine())],
            child: const YasomiApp(),
          ),
        );
        await tester.pumpAndSettle();
        dynamic app = tester.state(find.byType(YasomiApp));
        final job = <String, dynamic>{
          'id': 'mock-gallery-job',
          'filename': 'fixture.gif',
          'status': 'Complete',
          'path': '/mock-private/Yasomi/fixture.gif',
          'sha256': '0' * 64,
          'bytes': 68,
          'media': {...media('fixture'), 'download_allowed': true},
        };
        app.setState(() {
          app.downloads.add(job);
        });
        await tester.tap(find.text('Downloads'));
        await tester.pumpAndSettle();
        dynamic page = tester.state(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_DownloadsPage',
          ),
        );
        final pending = page.exportJob(job, false) as Future<void>;
        await tester.pump();
        await tester.tap(find.text('Discover'));
        await tester.pumpAndSettle();
        expect(page.mounted, isFalse);
        if (clearHistory) {
          app.setState(() {
            app.downloads.clear();
          });
          await app.save();
        }
        const uri = 'content://media/external/images/media/123';
        completion.complete({'status': 'saved', 'uri': uri});
        await pending;
        await tester.pumpAndSettle();
        final preferences = await SharedPreferences.getInstance();
        final stored = jsonDecode(preferences.getString('downloads')!) as List;
        if (clearHistory) {
          expect(app.downloads, isEmpty);
          expect(stored, isEmpty);
          expect(job['galleryUri'], isNull);
        } else {
          expect(job['galleryUri'], uri);
          expect((stored.single as Json)['galleryUri'], uri);
          expect(
            (stored.single as Json)['media']['attribution'],
            job['media']['attribution'],
          );
        }
      },
    );
  }
}
