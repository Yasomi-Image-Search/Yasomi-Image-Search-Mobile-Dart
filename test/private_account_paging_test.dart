import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/accounts.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'accounts_test.dart' show FixtureAccounts;

class PagedAccounts extends FixtureAccounts {
  int secondAttempts = 0;
  final delayed = <String, Completer<Json>>{};
  @override
  Future<Json> page(
    String account,
    String kind, {
    String? board,
    String? bookmark,
  }) async {
    calls.add('$account:$kind:${bookmark ?? 'first'}');
    if (delayed.containsKey(account)) {
      return delayed[account]!.future;
    }
    if (bookmark == 'page-2' && secondAttempts++ == 0) {
      throw StateError('Temporary fixture failure');
    }
    return {
      'items': [
        {
          'id': bookmark == null ? '101' : '102',
          'name': bookmark == null ? 'First board' : 'Second board',
          'description': 'Full private description',
        },
      ],
      'bookmark': bookmark == null ? 'page-2' : null,
    };
  }
}

void main() {
  testWidgets(
    'private page2 retry retains loaded rows and retries the failed cursor; details expose full text',
    (tester) async {
      final backend = PagedAccounts();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [accountBackendProvider.overrideWithValue(backend)],
          child: const MaterialApp(
            home: AccountContent(account: {'id': 'alice', 'username': 'Alice'}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('First board'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(backend.calls, [
        'alice:boards:first',
        'alice:boards:page-2',
        'alice:boards:page-2',
      ]);
      expect(find.text('First board'), findsOneWidget);
      expect(find.text('Second board'), findsOneWidget);
      await tester.tap(find.byTooltip('Account item details').first);
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        'Full private description',
      );
    },
  );
  testWidgets(
    'replacing account while private page is pending suppresses old account content',
    (tester) async {
      final backend = PagedAccounts();
      backend.delayed['alice'] = Completer<Json>();
      backend.delayed['bob'] = Completer<Json>();
      Widget content(String account) => ProviderScope(
        overrides: [accountBackendProvider.overrideWithValue(backend)],
        child: MaterialApp(
          home: AccountContent(account: {'id': account, 'username': account}),
        ),
      );
      await tester.pumpWidget(content('alice'));
      await tester.pump();
      await tester.pumpWidget(content('bob'));
      await tester.pump();
      backend.delayed['alice']!.complete({
        'items': [
          {'id': '101', 'name': 'Alice secret'},
        ],
        'bookmark': null,
      });
      backend.delayed['bob']!.complete({
        'items': [
          {'id': '102', 'name': 'Bob current'},
        ],
        'bookmark': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('Alice secret'), findsNothing);
      expect(find.text('Bob current'), findsOneWidget);
    },
  );
}
