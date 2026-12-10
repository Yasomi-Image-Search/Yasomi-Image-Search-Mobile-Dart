import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/local_search.dart';

import 'widget_test.dart' show FakeEngine;

void main() {
  test(
    'local suggestions are bounded, deduplicated and absent in private mode',
    () {
      final history = ['moon mission', 'MOON MISSION', 'moon rocks', 'moon'];
      expect(localHistorySuggestions(history, 'moo', privateSearch: false), [
        'moon mission',
        'moon rocks',
        'moon',
      ]);
      expect(localHistorySuggestions(history, 'moon', privateSearch: false), [
        'moon mission',
        'moon rocks',
      ]);
      expect(
        localHistorySuggestions(history, 'm', privateSearch: false),
        isEmpty,
      );
      expect(
        localHistorySuggestions(history, 'moo', privateSearch: true),
        isEmpty,
      );
      expect(
        localHistorySuggestions(
          List.generate(40, (i) => 'moon $i'),
          'moon',
          privateSearch: false,
        ),
        hasLength(5),
      );
      expect(
        localHistorySuggestions(
          [...List.filled(100, 'other'), 'moon outside budget'],
          'moon',
          privateSearch: false,
        ),
        isEmpty,
      );
    },
  );

  for (final privateSearch in [false, true]) {
    testWidgets(
      'typing uses local history without requests; private=$privateSearch',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'privateSearch': privateSearch,
          'queryHistory': ['moon mission', 'mars'],
        });
        final engine = FakeEngine();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [engineProvider.overrideWithValue(engine)],
            child: const YasomiApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('NASA'));
        await tester.pumpAndSettle();
        final input = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.hintText == 'Search images…',
        );
        await tester.enterText(input, 'moo');
        await tester.pumpAndSettle();
        expect(engine.calls, isEmpty);
        if (privateSearch) {
          expect(find.text('moon mission'), findsNothing);
          expect(find.textContaining('Local history'), findsNothing);
        } else {
          expect(find.text('moon mission'), findsOneWidget);
          await tester.tap(find.text('moon mission'));
          await tester.pumpAndSettle();
          expect(engine.calls, ['nasa:moon mission:1']);
          expect(
            tester.widget<TextField>(input).controller?.text,
            'moon mission',
          );
        }
      },
    );
  }

  testWidgets(
    'collection name search is case insensitive and does not change saved membership',
    (tester) async {
      final groups = jsonEncode({
        'Moon Archive': <String>[],
        'Mars Archive': <String>[],
      });
      SharedPreferences.setMockInitialValues({'collections': groups});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      final input = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Search collections',
      );
      await tester.enterText(input, 'mOoN');
      await tester.pumpAndSettle();
      expect(find.text('Moon Archive'), findsOneWidget);
      expect(find.text('Mars Archive'), findsNothing);
      await tester.enterText(input, 'unmatched');
      await tester.pumpAndSettle();
      expect(find.text('No matching collections.'), findsOneWidget);
      await tester.enterText(input, '');
      await tester.pumpAndSettle();
      expect(find.text('Moon Archive'), findsOneWidget);
      expect(find.text('Mars Archive'), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getString('collections'),
        groups,
      );
    },
  );
}
