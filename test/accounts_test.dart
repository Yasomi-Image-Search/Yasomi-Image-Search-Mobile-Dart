import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/accounts.dart';
import 'package:yasomi_mobile/src/engine.dart';

class FixtureAccounts implements AccountBackend {
  final identities = <Json>[
    {'id': 'alice', 'username': 'Alice'},
    {'id': 'bob', 'username': 'Bob'},
  ];
  final calls = <String>[];
  @override
  Future<List<Json>> accounts() async => [...identities];
  @override
  Future<Json> begin(String service) async {
    throw StateError('No live OAuth in fixture tests');
  }

  @override
  Future<Json?> poll(String transaction) async => null;
  @override
  Future<void> cancel(String transaction) async {}
  @override
  Future<void> disconnect(String account) async {
    identities.removeWhere((i) => i['id'] == account);
  }

  @override
  Future<Json> page(
    String account,
    String kind, {
    String? board,
    String? bookmark,
  }) async {
    calls.add('$account:$kind');
    return {
      'items': [
        {
          'id': '123',
          'name': '$account private board',
          'description': 'Visible only in this account',
        },
      ],
      'bookmark': null,
    };
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'account switching requests private content from selected identity only',
    (tester) async {
      final backend = FixtureAccounts();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountBackendProvider.overrideWithValue(backend)],
          child: const MaterialApp(home: AccountManager()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      expect(find.text('alice private board'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect(find.text('bob private board'), findsOneWidget);
      expect(find.text('alice private board'), findsNothing);
      expect(backend.calls, ['alice:boards', 'bob:boards']);
    },
  );
  testWidgets('malicious service URLs fail before an authentication request', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountBackendProvider.overrideWithValue(FixtureAccounts()),
        ],
        child: const MaterialApp(home: AccountManager()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'http://127.0.0.1/auth');
    await tester.tap(find.text('Connect Pinterest account'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter your trusted authentication service HTTPS origin.'),
      findsOneWidget,
    );
  });
}
