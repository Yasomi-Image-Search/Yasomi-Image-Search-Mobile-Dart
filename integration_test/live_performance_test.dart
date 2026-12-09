import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'actual Openverse controllers, persistence and metadata workflow',
    (tester) async {
      SharedPreferences.setPrefix(
        'yasomi_ci_live_${DateTime.now().microsecondsSinceEpoch}.',
      );
      final initialize = Stopwatch()..start();
      await NativeEngine.initialize();
      initialize.stop();
      final root = Platform.isAndroid
          ? Directory(
              '${(await getApplicationDocumentsDirectory()).path}/workflow',
            )
          : Directory('docs/benchmarks/debug-workflow');
      await root.create(recursive: true);
      final completed = Completer<Json>();
      await tester.pumpWidget(
        ProviderScope(
          child: YasomiApp(
            benchmarkOutput: '${root.path}/workflow.json',
            engineInitializeMs: initialize.elapsedMilliseconds,
            exitAfterBenchmark: false,
            onBenchmarkComplete: completed.complete,
          ),
        ),
      );
      final result = await tester.runAsync(
        () => completed.future.timeout(const Duration(seconds: 100)),
      );
      expect(result?['success'], isTrue, reason: result?['error'] as String?);
      expect(result?['results'], 20);
      if (Platform.isAndroid) expect(result?['duplicate_preserved'], true);
      expect(result?['favorite_persisted'], isTrue);
      expect(result?['collection_restored'], isTrue);
      expect(result?['history_persisted'], isTrue);
      if (Platform.isAndroid) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 8)),
        );
      }
      await tester.pumpWidget(const ProviderScope(child: YasomiApp()));
    },
    skip: !const bool.fromEnvironment('YASOMI_LIVE_TESTS'),
  );
}
