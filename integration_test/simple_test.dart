import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native engine loads and returns the registered provider catalog',
    (tester) async {
      await NativeEngine.initialize();
      final providers = await NativeEngine().providers();
      expect(providers.length, 30);
      expect(providers.any((p) => p['id'] == 'pinterest'), true);
      await expectLater(
        NativeEngine().mediaBytes('https://127.0.0.1/private'),
        throwsA(contains('non-public IP address')),
      );
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const ProviderScope(child: YasomiApp()));
      await tester.pumpAndSettle();
      expect(find.text('Hybrid Search'), findsOneWidget);
      await tester.tap(find.text('Pinterest'));
      await tester.pumpAndSettle();
      expect(find.text('Open provider'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      expect(find.text('Your collections'), findsOneWidget);
    },
  );
}
