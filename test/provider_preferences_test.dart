import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/library_snapshot.dart';
import 'package:yasomi_mobile/src/preferences.dart';

import 'library_snapshot_test.dart' show media;
import 'widget_test.dart' show FakeEngine;

class CacheEngine extends FakeEngine {
  final configurations = <(int, int)>[];
  Completer<void>? cachePending;
  @override
  Future<void> configureCache(int bytes, int ttlSeconds) async {
    configurations.add((bytes, ttlSeconds));
    await cachePending?.future;
  }
}

Future<dynamic> mount(WidgetTester tester, CacheEngine engine) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(engine)],
      child: const YasomiApp(),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state(find.byType(YasomiApp));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'Home provider favorite is independent of pin, hidden and order; reset and restore retain semantics',
    (tester) async {
      final engine = CacheEngine();
      final dynamic state = await mount(tester, engine);
      final nasaCard = find.ancestor(
        of: find.text('NASA'),
        matching: find.byType(Card),
      );
      await tester.tap(
        find.descendant(
          of: nasaCard,
          matching: find.byTooltip('Favorite provider'),
        ),
      );
      await tester.pumpAndSettle();
      expect(state.favoriteProviders, {'nasa'});
      expect(state.pinned, isEmpty);
      expect(state.favorites, isEmpty);
      await tester.tap(
        find.descendant(of: nasaCard, matching: find.byTooltip('Pin provider')),
      );
      await tester.pumpAndSettle();
      expect(state.favoriteProviders, {'nasa'});
      expect(state.pinned, {'nasa'});
      expect(
        state.updatePreferences({
          'providerOrder': ['openverse', 'nasa'],
          'hidden': ['nasa'],
        }),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.text('NASA'), findsNothing);
      expect(state.favoriteProviders, {'nasa'});
      final exported = state.librarySnapshot()['preferences'] as Json;
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('favoriteProviders'), ['nasa']);
      expect(
        await state.configurePreferences(defaultPreferences, reset: true),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(state.favoriteProviders, isEmpty);
      expect(state.pinned, isEmpty);
      expect(state.updatePreferences(exported), isTrue);
      await tester.pumpAndSettle();
      expect(state.favoriteProviders, {'nasa'});
      expect(state.pinned, {'nasa'});
      expect(state.hidden, {'nasa'});
      expect(state.providerOrder, ['openverse', 'nasa']);
      await tester.pumpWidget(const SizedBox.shrink());
      final dynamic restored = await mount(tester, engine);
      expect(restored.favoriteProviders, {'nasa'});
      expect(restored.pinned, {'nasa'});
    },
  );

  testWidgets(
    'proposed setting exceeding complete backup budget changes neither RAM nor disk nor native cache',
    (tester) async {
      final engine = CacheEngine();
      final dynamic state = await mount(tester, engine);
      var bytes = utf8.encode(jsonEncode(state.librarySnapshot())).length;
      const target = maxLibrarySnapshotBytes - 80;
      for (var i = 0; ; i++) {
        final record = checkedLibraryRecord(media('$i'));
        final overhead =
            utf8.encode(jsonEncode(record)).length + (i == 0 ? 0 : 1);
        final available = target - bytes - overhead;
        if (available < 0) break;
        final count = available.clamp(0, 16000).toInt();
        record['description'] = 'x' * count;
        state.favorites['artic:$i'] = record;
        bytes += overhead + count;
        if (count < 16000) break;
      }
      await state.save();
      final before = jsonEncode(state.librarySnapshot());
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList('blockedTags');
      final calls = engine.configurations.length;
      expect(
        state.updatePreferences({
          'blockedTags': ['x' * 128],
        }),
        isFalse,
      );
      expect(jsonEncode(state.librarySnapshot()), before);
      expect(prefs.getStringList('blockedTags'), stored);
      expect(
        await state.configurePreferences({
          'blockedTags': ['x' * 128],
          'cacheMiB': 512,
        }),
        isFalse,
      );
      expect(engine.configurations.length, calls);
      expect(jsonEncode(state.librarySnapshot()), before);
    },
  );

  testWidgets(
    'cachePending reset cannot overwrite later privacy choice; native cache is restored',
    (tester) async {
      final engine = CacheEngine();
      final dynamic state = await mount(tester, engine);
      expect(await state.configurePreferences({'cacheMiB': 64}), isTrue);
      engine.cachePending = Completer<void>();
      final reset = state.configurePreferences(
        defaultPreferences,
        reset: true,
      ) as Future<bool>;
      await tester.pump();
      expect(state.updatePreferences({'privateSearch': false}), isTrue);
      engine.cachePending!.complete();
      expect(await reset, isFalse);
      expect(state.privateSearch, isFalse);
      expect(state.cacheMiB, 64);
      expect(engine.configurations.last, (64 * 1024 * 1024, 300));
      await tester.pumpAndSettle();
    },
  );
}
