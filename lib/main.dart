import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NativeEngine.initialize();
  runApp(const ProviderScope(child: YasomiApp()));
}
