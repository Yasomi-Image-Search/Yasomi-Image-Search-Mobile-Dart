import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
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
      await tester.pumpWidget(const ProviderScope(child: YasomiApp()));
      await tester.pumpAndSettle();
      expect(find.text('Search images'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'moon');
      await tester.tap(find.byTooltip('Search from Home'));
      final deadline = DateTime.now().add(const Duration(seconds: 45));
      while (find.byType(MediaGrid).evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(
        find.byType(MediaGrid),
        findsOneWidget,
        reason: 'Opening the app and submitting its real search form must show results',
      );
      expect(find.text('Openverse'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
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
      expect(result?['schema_version'], 2);
      expect(result?['workload_id'], 'yasomi-openverse-moon-full-v1');
      final response = result?['search_first_response_ms'];
      final bytes = result?['search_first_thumbnail_bytes_ms'];
      expect(response, isA<num>());
      expect(bytes, isA<num>());
      expect((response as num).isFinite, isTrue);
      expect((bytes as num).isFinite, isTrue);
      expect(response, greaterThanOrEqualTo(0));
      expect(bytes, greaterThanOrEqualTo(response));
      final definitions = result?['metric_definitions'] as Map?;
      expect(definitions?['search_first_response_ms'], isA<String>());
      expect(definitions?['search_first_thumbnail_bytes_ms'], isA<String>());
      if (Platform.isAndroid) expect(result?['duplicate_preserved'], true);
      expect(result?['download_provider_directory'], isTrue);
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
