import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yasomi_mobile/src/media.dart';

class PressureProbe with WidgetsBindingObserver {
  int callbacks = 0;
  @override
  void didHaveMemoryPressure() {
    callbacks++;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android OS trim releases the codec and explicit reload presents a real frame',
    (tester) async {
      expect(Platform.isAndroid, true);
      final probe = PressureProbe();
      WidgetsBinding.instance.addObserver(probe);
      try {
        final bytes = base64Decode(
          'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAAh+QQBAAAAACwAAAAAAQABAAACAUQAOw==',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 240,
                  height: 160,
                  child: BoundedMedia(
                    key: const ValueKey('trim-preview'),
                    bytes: bytes,
                    size: 120,
                    fit: BoxFit.contain,
                    showPlaybackControls: true,
                  ),
                ),
              ),
            ),
          ),
        );
        final dynamic state = tester.state(
          find.byKey(const ValueKey('trim-preview')),
        );
        Future<void> waitFor(bool Function() ready) async {
          for (var i = 0; i < 80 && !ready(); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 250)),
            );
            await tester.pump();
          }
          expect(ready(), true);
        }

        await waitFor(() => state.codec != null && state.image != null);
        await tester.tap(find.text('Play animation'));
        await tester.pump();
        expect(state.playing, true);
        final before = probe.callbacks;
        // The hosted owner sends the OS signal; this test never invokes the observer.
        debugPrint('YASOMI_TRIM_READY_v1');
        await waitFor(
          () => probe.callbacks > before && state.memoryPaused == true,
        );
        expect(state.codec, null);
        expect(state.image, isNotNull);
        expect(state.playing, false);
        final priorFrames = state.decodedFrames as int;
        await tester.tap(find.text('Reload animation'));
        await tester.pump();
        await waitFor(
          () => state.codec != null && state.decodedFrames > priorFrames,
        );
        expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
        final root = await getApplicationDocumentsDirectory();
        await File('${root.path}/android-memory-trim.json').writeAsString(
          jsonEncode({
            'schema_version': 1,
            'source_sha': const String.fromEnvironment(
              'YASOMI_TEST_SOURCE_SHA',
            ),
            'success': true,
            'fixture_only': true,
            'debug_harness': true,
            'observed_memory_pressure_callbacks': probe.callbacks - before,
            'codec_released': true,
            'retained_visible_frame': true,
            'resumed_decoded_frame': true,
            'signal': 'adb am send-trim-memory RUNNING_CRITICAL',
          }),
          flush: true,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 2)),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 200));
        expect(decodeBudget.active, 0);
        expect(decodeBudget.waiting, 0);
      } finally {
        WidgetsBinding.instance.removeObserver(probe);
      }
    },
  );
}
