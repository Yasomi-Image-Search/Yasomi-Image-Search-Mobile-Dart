import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/preferences.dart';

import 'provider_preferences_test.dart' show CacheEngine, mount;

void main() {
  testWidgets(
    'invalid legacy recent-provider values cannot block the saved library',
    (tester) async {
      for (final value in [123, '../private']) {
        SharedPreferences.setMockInitialValues({
          'rememberProvider': true,
          'privateSearch': false,
          'lastProvider': value,
        });
        final dynamic state = await mount(tester, CacheEngine());
        expect(state.prefs, isNotNull);
        expect(state.lastProvider, null);
        expect(find.text('Find your next inspiration.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
  test(
    'provider remembrance rejects invalid identities and private sessions',
    () {
      expect(rememberedProvider(true, false, 'nasa'), 'nasa');
      for (final id in ['', '../private', 'x' * 65, 123]) {
        expect(rememberedProvider(true, false, id), null);
      }
      expect(rememberedProvider(false, false, 'nasa'), null);
      expect(rememberedProvider(true, true, 'nasa'), null);
    },
  );
  testWidgets(
    'Home stays initial; provider resume is opt-in, local and cleared by privacy or reset',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final engine = CacheEngine();
      dynamic state = await mount(tester, engine);
      await tester.tap(find.text('NASA'));
      await tester.pumpAndSettle();
      expect(state.lastProvider, null);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        state.updatePreferences({
          'rememberProvider': true,
          'privateSearch': false,
        }),
        true,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('NASA'));
      await tester.pumpAndSettle();
      expect(state.lastProvider, 'nasa');
      expect(engine.calls, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Resume NASA'), findsOneWidget);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('lastProvider'), 'nasa');
      final backup = jsonEncode(state.librarySnapshot());
      expect(backup, isNot(contains('lastProvider')));
      await tester.pumpWidget(const SizedBox());
      state = await mount(tester, engine);
      expect(find.text('Find your next inspiration.'), findsOneWidget);
      expect(find.text('Resume NASA'), findsOneWidget);
      await tester.tap(find.text('Resume NASA'));
      await tester.pumpAndSettle();
      expect(engine.calls, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        state.updatePreferences({
          'hidden': ['nasa'],
        }),
        true,
      );
      await tester.pumpAndSettle();
      expect(find.text('Resume NASA'), findsNothing);
      expect(state.updatePreferences({'privateSearch': true}), true);
      await tester.pumpAndSettle();
      expect(state.lastProvider, null);
      expect(preferences.getString('lastProvider'), null);
      expect(
        await state.configurePreferences(defaultPreferences, reset: true),
        true,
      );
      await tester.pumpAndSettle();
      expect(state.rememberProvider, false);
    },
  );
}
