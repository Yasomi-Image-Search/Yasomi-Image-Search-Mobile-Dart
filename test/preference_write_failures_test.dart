import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/preference_writer.dart';

import 'library_snapshot_test.dart' show media;
import 'widget_test.dart' show FakeEngine;

/// Models the pinned legacy API: cache changes before asynchronous platform I/O.
class ControlledPreferences implements SharedPreferences {
  ControlledPreferences(Map<String, Object> initial)
    : disk = Map.of(initial),
      cache = Map.of(initial);
  final Map<String, Object> disk;
  final Map<String, Object> cache;
  String? failureKey;
  bool throwFailure = false;
  bool holdNextPrivacyFalse = false;
  final held = Completer<void>();
  final release = Completer<void>();
  int activeWrites = 0;
  int peakWrites = 0;
  int ttlWrites = 0;
  Object? copy(Object? value) =>
      value is List ? List<String>.from(value) : value;
  Future<bool> write(String key, Object? value) async {
    if (key == 'cacheTTL') {
      ttlWrites++;
    }
    if (value == null) {
      cache.remove(key);
    } else {
      cache[key] = copy(value)!;
    }
    activeWrites++;
    if (activeWrites > peakWrites) {
      peakWrites = activeWrites;
    }
    try {
      if (key == 'privateSearch' && value == false && holdNextPrivacyFalse) {
        holdNextPrivacyFalse = false;
        held.complete();
        await release.future;
      }
      if (key == failureKey) {
        if (throwFailure) {
          throw StateError('Injected persistent platform failure');
        }
        return false;
      }
      if (value == null) {
        disk.remove(key);
      } else {
        disk[key] = copy(value)!;
      }
      return true;
    } finally {
      activeWrites--;
    }
  }

  @override
  Object? get(String key) => copy(cache[key]);
  @override
  String? getString(String key) => cache[key] as String?;
  @override
  bool? getBool(String key) => cache[key] as bool?;
  @override
  int? getInt(String key) => cache[key] as int?;
  @override
  List<String>? getStringList(String key) =>
      (cache[key] as List?)?.cast<String>().toList();
  @override
  Future<bool> setBool(String key, bool value) => write(key, value);
  @override
  Future<bool> setInt(String key, int value) => write(key, value);
  @override
  Future<bool> setString(String key, String value) => write(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      write(key, value);
  @override
  Future<bool> remove(String key) => write(key, null);
  @override
  Future<void> reload() async {
    cache
      ..clear()
      ..addAll(disk);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unexpected preferences API');
}

Future<dynamic> mount(WidgetTester tester, ControlledPreferences store) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineProvider.overrideWithValue(FakeEngine()),
        preferencesProvider.overrideWith((ref) async => store),
      ],
      child: const YasomiApp(),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state(find.byType(YasomiApp));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('slow storage coalesces intermediate snapshots into the latest pending state', () async {
    final store = ControlledPreferences({'privateSearch': true});
    store.holdNextPrivacyFalse = true;
    final writer = PreferenceWriter(store);
    final first = writer.write({'privateSearch': false, 'cacheTTL': 0});
    await store.held.future;
    final pending = [
      for (var i = 1; i <= 50; i++)
        writer.write({'privateSearch': true, 'cacheTTL': i}),
    ];
    store.release.complete();
    expect(await Future.wait([first, ...pending]), everyElement(isTrue));
    expect(store.disk['privateSearch'], true);
    expect(store.disk['cacheTTL'], 50);
    expect(store.ttlWrites, 2);
    expect(store.peakWrites, 1);
  });
  for (final throwing in [false, true]) {
    testWidgets(
      '${throwing ? 'throwing' : 'false'} write is visible and preserves previously valid library on disk',
      (tester) async {
        final store = ControlledPreferences({
          'privateSearch': true,
          'favorites': [jsonEncode(media('1'))],
          'collections': jsonEncode({
            'Gallery': ['artic:1'],
          }),
          'collectionCovers': jsonEncode({'Gallery': 'artic:1'}),
        });
        final before = Map<String, Object>.from(store.disk);
        final dynamic state = await mount(tester, store);
        store.failureKey = 'collections';
        store.throwFailure = throwing;
        state.changeLibrary((saved, groups, covers, _) {
          saved['artic:2'] = media('2');
          groups['New'] = <String>{'artic:2'};
          covers['New'] = 'artic:2';
        });
        expect(await state.save(), isFalse);
        await tester.pumpAndSettle();
        expect(store.disk['favorites'], before['favorites']);
        expect(store.disk['collections'], before['collections']);
        expect(store.disk['collectionCovers'], before['collectionCovers']);
        expect(store.disk, before);
        expect(find.textContaining('Local save failed'), findsOneWidget);
        expect((state.librarySnapshot()['favorites'] as List).length, 2);
        store.failureKey = null;
        expect(await state.save(), isTrue);
        await tester.pumpAndSettle();
        expect(find.textContaining('Local save failed'), findsNothing);
        expect(
          (jsonDecode(store.disk['collections'] as String) as Json)['New'],
          ['artic:2'],
        );
      },
    );
  }
  testWidgets('latest privacy choice wins overlapping delayed writes', (
    tester,
  ) async {
    final store = ControlledPreferences({'privateSearch': true});
    final dynamic state = await mount(tester, store);
    store.holdNextPrivacyFalse = true;
    state.updatePreferences({'privateSearch': false});
    await store.held.future;
    state.updatePreferences({'privateSearch': true});
    final latest = state.save();
    await tester.pumpAndSettle();
    store.release.complete();
    await latest;
    await tester.pumpAndSettle();
    expect(state.privateSearch, isTrue);
    expect(store.disk['privateSearch'], true);
    expect(store.peakWrites, 1);
  });
}
