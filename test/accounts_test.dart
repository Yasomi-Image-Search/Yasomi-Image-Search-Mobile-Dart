import 'dart:async';
import 'dart:convert';

import 'package:yasomi_mobile/src/credentials.dart';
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

class MemoryCredentials extends CredentialStore {
  MemoryCredentials(this.values);
  final Map<String, String> values;
  int writes = 0;
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    writes++;
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'disconnect wins over a delayed private page and refreshed credentials',
    () async {
      final account = 'a' * 64;
      final session = jsonEncode({
        'profile': {'id': account},
        'token': 'initial',
      });
      final vault = MemoryCredentials({'pinterest:$account': session});
      final response = Completer<String>();
      final started = Completer<void>();
      final backend = NativeAccountBackend(
        vault: vault,
        pageRequest: ({required session, required kind, board, bookmark}) {
          started.complete();
          return response.future;
        },
      );
      final page = backend.page(account, 'boards');
      await started.future;
      final failed = expectLater(page, throwsStateError);
      final disconnect = backend.disconnect(account);
      response.complete(
        jsonEncode({
          'session': session,
          'page': {'private': true},
        }),
      );
      await Future.wait([failed, disconnect]);
      expect(vault.values, isEmpty);
      expect(vault.writes, 0);
      expect(await backend.accounts(), isEmpty);
    },
  );
  test('concurrent account pages serialize refresh rotation', () async {
    final account = 'b' * 64;
    String session(String token) => jsonEncode({
      'profile': {'id': account},
      'token': token,
    });
    final vault = MemoryCredentials({'pinterest:$account': session('initial')});
    final first = Completer<String>();
    final started = Completer<void>();
    final tokens = <String>[];
    final backend = NativeAccountBackend(
      vault: vault,
      pageRequest: ({required session, required kind, board, bookmark}) async {
        tokens.add((jsonDecode(session) as Json)['token'] as String);
        if (tokens.length == 1) {
          started.complete();
          return first.future;
        }
        return jsonEncode({
          'session': session,
          'page': {'items': []},
        });
      },
    );
    final one = backend.page(account, 'boards');
    await started.future;
    final two = backend.page(account, 'boards');
    await Future<void>.delayed(Duration.zero);
    expect(tokens, ['initial']);
    first.complete(
      jsonEncode({
        'session': session('rotated'),
        'page': {'items': []},
      }),
    );
    await Future.wait([one, two]);
    expect(tokens, ['initial', 'rotated']);
    expect(vault.writes, 2);
  });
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
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Advanced service settings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'http://127.0.0.1/auth');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect Pinterest account'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter your trusted authentication service HTTPS origin.'),
      findsOneWidget,
    );
  });
}
