import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/accounts.dart';
import 'package:yasomi_mobile/src/media.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FixtureAccounts;
import 'widget_test.dart' show FakeEngine;

class ImageAccounts extends FixtureAccounts implements PrivateAccountMedia {
  final jobs = <String, Completer<Uint8List>>{};
  final identitiesRequested = <String>[];
  final cancelled = <String>[];
  @override
  Future<Uint8List> image(String account, String url, String job) {
    identitiesRequested.add(account);
    return (jobs[job] = Completer<Uint8List>()).future;
  }

  @override
  Future<void> cancelImage(String job) async {
    cancelled.add(job);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'Home saved-session badge follows account disconnect without displaying account names',
    (tester) async {
      final backend = FixtureAccounts();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountBackendProvider.overrideWithValue(backend),
            engineProvider.overrideWithValue(FakeEngine()),
          ],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      final badge = find.descendant(
        of: find.byTooltip('Account manager'),
        matching: find.byType(Badge),
      );
      expect(tester.widget<Badge>(badge).isLabelVisible, isTrue);
      expect(find.text('Alice'), findsNothing);
      await tester.tap(find.byTooltip('Account manager'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Disconnect account').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Disconnect account').first);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(badge).isLabelVisible, isFalse);
    },
  );
  testWidgets(
    'private avatar replacement cancels old work, clears old bytes and suppresses late return',
    (tester) async {
      final backend = ImageAccounts();
      Widget image(String id) => ProviderScope(
        overrides: [accountBackendProvider.overrideWithValue(backend)],
        child: MaterialApp(
          home: PrivateAccountImage(
            account: id,
            url: 'https://i.pinimg.com/avatar/$id.gif',
          ),
        ),
      );
      await tester.pumpWidget(image('alice'));
      await tester.pump();
      final first = backend.jobs.entries.single;
      await tester.pumpWidget(image('bob'));
      await tester.pump();
      expect(backend.cancelled, contains(first.key));
      expect(backend.identitiesRequested, ['alice', 'bob']);
      final fixture = File('test/fixtures/two-frame.gif').readAsBytesSync();
      first.value.complete(fixture);
      await tester.pump();
      expect(find.byType(BoundedMedia), findsNothing);
      backend.jobs.values.last.complete(fixture);
      for (
        var i = 0;
        i < 30 &&
            find
                .byWidgetPredicate((w) => w is RawImage && w.image != null)
                .evaluate()
                .isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.byType(BoundedMedia), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is RawImage && w.image != null),
        findsOneWidget,
      );
      await tester.pumpWidget(image('alice'));
      await tester.pump();
      expect(find.byType(BoundedMedia), findsNothing);
      final pending = backend.jobs.entries.last;
      await tester.pumpWidget(const SizedBox.shrink());
      expect(backend.cancelled, contains(pending.key));
      pending.value.complete(fixture);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
