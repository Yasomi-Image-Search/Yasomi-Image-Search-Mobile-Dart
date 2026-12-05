import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app.dart';
import 'src/engine.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final option = arguments
      .where((arg) => arg.startsWith('--benchmark-output='))
      .firstOrNull;
  final output = option?.substring('--benchmark-output='.length);
  final smoke = arguments.contains('--yasomi-smoke-test');
  if (output != null || smoke) {
    SharedPreferences.setPrefix(
      'yasomi_benchmark_${DateTime.now().microsecondsSinceEpoch}.',
    );
  }
  final initialize = Stopwatch()..start();
  await NativeEngine.initialize();
  initialize.stop();
  runApp(
    ProviderScope(
      child: YasomiApp(
        benchmarkOutput: output,
        engineInitializeMs: initialize.elapsedMilliseconds,
      ),
    ),
  );
  if (smoke && output == null) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(seconds: 2));
      exit(0);
    });
  }
}
