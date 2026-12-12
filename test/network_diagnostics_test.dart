import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/preferences.dart';

import 'widget_test.dart' show FakeEngine;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('network and rendering settings are bounded and restored', () {
    final settings = validatedPreferences({
      'searchConcurrency': 999,
      'searchTimeoutSeconds': -1,
      'surfaceTint': 500,
    });
    expect(settings['searchConcurrency'], 4);
    expect(settings['searchTimeoutSeconds'], 5);
    expect(settings['surfaceTint'], 100);
    expect(validatedPreferences(settings), settings);
  });
  testWidgets(
    'one network worker times out and cancels native request before independently continuing',
    (tester) async {
      final engine = FakeEngine()..pending = Completer<Json>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      final dynamic state = tester.state(find.byType(YasomiApp));
      expect(
        state.updatePreferences({
          'searchConcurrency': 1,
          'searchTimeoutSeconds': 5,
        }),
        isTrue,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hybrid Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'deadline fixture');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(engine.calls, ['nasa:deadline fixture:1']);
      await tester.pump(const Duration(seconds: 6));
      expect(engine.cancelled.length, 1);
      expect(engine.calls.length, 2);
      expect(find.textContaining('Provider search timed out'), findsOneWidget);
      engine.pending!.complete({
        'results': <Json>[],
        'errors': <Json>[],
        'next_pages': <String, dynamic>{},
      });
      await tester.pumpAndSettle();
      expect(engine.calls, [
        'nasa:deadline fixture:1',
        'openverse:deadline fixture:1',
      ]);
      expect(find.textContaining('Provider search timed out'), findsOneWidget);
    },
  );
  testWidgets(
    'diagnostics copy contains only public counters and tint has a real performance fallback',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'queryHistory': ['private-query-secret'],
        'downloadDirectory': '/private/path-secret',
      });
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      final dynamic state = tester.state(find.byType(YasomiApp));
      final baseline = Theme.of(tester.element(find.byType(Card).first))
          .cardTheme
          .color;
      state.updatePreferences({'surfaceTint': 100});
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(Card).first)).cardTheme.color,
        isNot(baseline),
      );
      state.updatePreferences({'performance': true});
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(Card).first)).cardTheme.color,
        baseline,
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Local diagnostics'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Local diagnostics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy diagnostics'));
      await tester.pumpAndSettle();
      final report = jsonDecode(copied!) as Json;
      expect(report['provider_count'], 3);
      expect(report['search_enabled_providers'], 2);
      expect(report['cache_bytes'], 32 * 1024 * 1024);
      expect(copied, isNot(contains('private-query-secret')));
      expect(copied, isNot(contains('path-secret')));
      expect(report.keys, isNot(contains('queries')));
      expect(report.keys, isNot(contains('accounts')));
    },
  );
}
