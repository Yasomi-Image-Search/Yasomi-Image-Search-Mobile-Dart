import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/download_locations.dart';

class FakeEngine extends Engine {
  @override
  Future<List<Json>> present(
    List<Json> results,
    String query,
    String ordering,
    List<String> providerOrder, {
    Json filters = const {},
    Json? previewSamples,
  }) async {
    presentations.add(Map<String, dynamic>.of(filters));
    return results
        .map(
          (m) => <String, dynamic>{
            'representative': m,
            'sources': [m],
            'visually_similar': false,
          },
        )
        .toList();
  }

  final presentations = <Json>[];
  final calls = <String>[];
  final cancelled = <String>[];
  final safeModes = <bool>[];
  final delays = <String, Completer<Json>>{};
  Completer<Json>? pending;
  @override
  Future<void> cancelSearch(String requestId) async {
    cancelled.add(requestId);
  }

  @override
  Future<List<Json>> providers() async => [
    {
      'id': 'nasa',
      'name': 'NASA',
      'category': 'Archive',
      'status': 'Available',
      'search': true,
      'homepage': 'https://images.nasa.gov',
    },
    {
      'id': 'pinterest',
      'name': 'Pinterest',
      'category': 'Inspiration',
      'status': 'Browser only',
      'search': false,
      'homepage': 'https://pinterest.com',
    },
    {
      'id': 'openverse',
      'name': 'Openverse',
      'category': 'Open media',
      'status': 'Available',
      'search': true,
      'homepage': 'https://openverse.org',
    },
  ];
  @override
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  }) async {
    calls.add('$provider:$query:$page');
    safeModes.add(safeOnly);
    if (delays.containsKey(query)) return delays[query]!.future;
    if (pending != null) return pending!.future;
    return {
      'results': [],
      'errors': [
        {'provider': provider, 'message': 'Provider offline'},
      ],
      'next_pages': <String, dynamic>{},
    };
  }
}

class PagingEngine extends FakeEngine {
  PagingEngine({this.throwFailure = false});
  final bool throwFailure;
  int secondPageAttempts = 0;
  @override
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  }) async {
    calls.add('$provider:$query:$page');
    final fail = provider == 'nasa' && page == 2 && secondPageAttempts++ == 0;
    if (fail && throwFailure) throw StateError('page2 unavailable');
    return {
      'results': fail
          ? <Json>[]
          : [
              <String, dynamic>{
                'provider': provider,
                'id': '$page',
                'title': '$provider page$page',
                'source_url': 'https://example.org/$provider/$page',
              },
            ],
      'errors': fail
          ? [
              <String, dynamic>{
                'provider': provider,
                'message': 'page2 unavailable',
              },
            ]
          : <Json>[],
      'next_pages': fail
          ? <String, dynamic>{}
          : <String, dynamic>{
              provider: provider == 'openverse' && page == 1 ? 7 : page + 1,
            },
    };
  }
}

class PendingDownloadEngine extends FakeEngine {
  final jobs = <String, Completer<Json>>{};
  final names = <String>[];
  final roots = <String>[];
  int active = 0;
  int peak = 0;
  @override
  Future<Json> download(
    Json media,
    String directory,
    String filename,
    String jobId,
  ) {
    active++;
    if (active > peak) peak = active;
    names.add(filename);
    roots.add(directory);
    final pending = Completer<Json>();
    jobs[jobId] = pending;
    return pending.future.whenComplete(() => active--);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('similar preview matching is opt-in on the search route', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hybrid Search'));
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(FilterChip, 'Match similar previews');
    expect(tester.widget<FilterChip>(chip).selected, false);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(chip).selected, true);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(chip).selected, false);
  });
  testWidgets(
    'named presets restore usable sources, persist selection and reset with preferences',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'hybridPresets': jsonEncode({
          'Sky': ['nasa', 'pinterest', 'obsolete'],
        }),
        'queryHistory': ['preserved history'],
        'downloadConcurrency': 4,
        'filenameTemplate': '{date}-{title}',
      });
      final engine = FakeEngine();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hybrid Search'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(DropdownButton<String>, 'Provider preset'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sky · 1/3 available').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'NASA'))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Openverse'))
            .selected,
        isFalse,
      );
      expect(engine.calls, isEmpty);
      await tester.tap(find.text('Save preset'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Night');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect((jsonDecode(prefs.getString('hybridPresets')!) as Json)['Night'], [
        'nasa',
      ]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final reset = find.text('Reset preferences');
      await tester.scrollUntilVisible(reset, 300);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(jsonDecode(prefs.getString('hybridPresets')!), isEmpty);
      expect(prefs.getInt('downloadConcurrency'), 2);
      expect(prefs.getString('filenameTemplate'), '{provider}-{id}');
      expect(prefs.getStringList('queryHistory'), ['preserved history']);
    },
  );
  testWidgets(
    'new queued downloads fill free workers without exceeding the configured limit',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'downloadConcurrency': 2,
        'filenameTemplate': '{title}',
        'downloadDirectory': Directory.systemTemp.path,
        'favorites': List.generate(
          3,
          (i) => jsonEncode({
            'provider': 'artic',
            'id': '$i',
            'title': 'Work $i',
            'source_url': 'https://www.artic.edu/artworks/$i',
            'original_url': 'https://images.example.org/$i.png',
            'format': 'png',
            'download_allowed': true,
          }),
        ),
      });
      final engine = PendingDownloadEngine();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('Work $i'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Download'));
        await tester.tap(find.text('Download'));
        await tester.pump();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(engine.jobs.length, 2);
      expect(engine.peak, 2);
      engine.jobs.values.first.complete({
        'path': '/fixture/complete.png',
        'bytes': 1,
        'sha256': 'a' * 64,
      });
      await tester.pumpAndSettle();
      expect(engine.jobs.length, 3);
      expect(engine.peak, 2);
      expect(
        engine.names.every(
          (name) => name.startsWith('Work-') && name.endsWith('.png'),
        ),
        isTrue,
      );
      expect(engine.roots.toSet(), {
        providerDownloadDirectory(Directory.systemTemp.path, 'artic'),
      });
      for (final pending in engine.jobs.values) {
        if (!pending.isCompleted) {
          pending.complete({
            'path': '/fixture/complete.png',
            'bytes': 1,
            'sha256': 'a' * 64,
          });
        }
      }
      await tester.pumpAndSettle();
      final saved = jsonDecode(
        (await SharedPreferences.getInstance()).getString('downloads')!,
      ) as List;
      expect(saved.where((job) => job['status'] == 'Complete').length, 3);
    },
  );
  for (final throwing in [false, true]) {
    testWidgets(
      'page2 ${throwing ? "exception" : "error"} retries exactly page2 and preserves other providers',
      (tester) async {
        final engine = PagingEngine(throwFailure: throwing);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [engineProvider.overrideWithValue(engine)],
            child: const YasomiApp(),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hybrid Search'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'moon');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Load more'));
        await tester.pumpAndSettle();
        expect(engine.calls, containsAll(['nasa:moon:2', 'openverse:moon:7']));
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(engine.calls.where((c) => c == 'nasa:moon:2').length, 2);
        expect(engine.calls.where((c) => c == 'nasa:moon:1').length, 1);
        expect(engine.calls.where((c) => c == 'openverse:moon:7').length, 1);
        final rows = tester
            .widget<MediaGrid>(find.byType(MediaGrid).last)
            .items;
        expect(
          rows.any((r) => r['provider'] == 'openverse' && r['id'] == '7'),
          isTrue,
        );
        await tester.tap(find.text('Load more'));
        await tester.pumpAndSettle();
        expect(engine.calls, containsAll(['nasa:moon:3', 'openverse:moon:8']));
        final count = engine.calls.length;
        await tester.enterText(find.byType(TextField), 'unsubmitted draft');
        await tester.pumpAndSettle();
        expect(find.text('Load more'), findsNothing);
        expect(find.byType(MediaGrid), findsNothing);
        expect(engine.calls.length, count);
      },
    );
  }
  testWidgets(
    'pending preference hydration blocks interaction until privacy settings load',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'privateSearch': true,
        'queryHistory': ['preserved'],
      });
      final pending = Completer<SharedPreferences>();
      final engine = FakeEngine();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            engineProvider.overrideWithValue(engine),
            preferencesProvider.overrideWith((ref) => pending.future),
          ],
          child: const YasomiApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Loading local preferences…'), findsOneWidget);
      expect(find.text('Hybrid Search'), findsNothing);
      expect(engine.calls, isEmpty);
      pending.complete(await SharedPreferences.getInstance());
      await tester.pumpAndSettle();
      expect(find.text('Hybrid Search'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('privateSearch'), isTrue);
      expect(prefs.getStringList('queryHistory'), ['preserved']);
    },
  );
  testWidgets(
    'damaged saved metadata stays untouched and cannot expose partial home state',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'favorites': ['not-json'],
        'privateSearch': false,
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry storage'), findsOneWidget);
      expect(find.text('Hybrid Search'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('favorites'), ['not-json']);
      expect(prefs.getBool('privateSearch'), isFalse);
    },
  );
  test('remote URL boundary rejects local and executable schemes', () {
    expect(publicHttps('http://example.org/a'), isNull);
    expect(publicHttps('file:///etc/passwd'), isNull);
    expect(publicHttps('https://localhost/a'), isNull);
    expect(publicHttps('https://127.0.0.1/a'), isNull);
    expect(publicHttps('https://user:pass@example.org/a'), isNull);
    expect(publicHttps('https://images.nasa.gov/a'), isNotNull);
  });
  testWidgets(
    'home defaults to providers; dedicated search surfaces errors and retry',
    (tester) async {
      final engine = FakeEngine();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hybrid Search'), findsOneWidget);
      await tester.tap(find.text('NASA'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'moon');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(engine.calls, ['nasa:moon:1']);
      expect(find.text('nasa: Provider offline'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(engine.calls.length, 2);
    },
  );
  testWidgets('a fresh home submits a public search in the app', (
    tester,
  ) async {
    final engine = FakeEngine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(engine)],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'moon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(engine.calls, ['openverse:moon:1']);
    expect(find.text('Openverse'), findsOneWidget);
  });
  testWidgets('changing Hybrid sources waits for the next search', (
    tester,
  ) async {
    final engine = FakeEngine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(engine)],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hybrid Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'moon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    final before = List<String>.of(engine.calls);
    expect(before, isNotEmpty);
    await tester.tap(find.widgetWithText(FilterChip, 'NASA'));
    await tester.pumpAndSettle();
    expect(engine.calls, before);
    expect(find.text('Submit a search to find images.'), findsOneWidget);
  });
  test('Pinterest searches open its results page', () {
    Uri? open(String id, String query) =>
        websiteUri({'id': id, 'homepage': 'https://www.pinterest.com'}, query);
    expect(
      open('pinterest', ' blue moon&x=1 ').toString(),
      'https://www.pinterest.com/search/pins/?q=blue+moon%26x%3D1',
    );
    expect(open('pinterest', ' ').toString(), 'https://www.pinterest.com');
    expect(open('tumblr', 'moon').toString(), 'https://www.pinterest.com');
  });
  testWidgets('Pinterest is listed and hands searches to the browser', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    final pinterest = find.text('Pinterest').hitTestable();
    await tester.scrollUntilVisible(
      pinterest,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(pinterest);
    await tester.pumpAndSettle();
    expect(find.text('Search Pinterest'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });
  testWidgets('performance setting persists', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Performance mode'));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('performance'),
      true,
    );
  });
  testWidgets(
    'collections can be created and renamed with persisted metadata',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Space',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Space'), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getString('collections'),
        contains('Space'),
      );
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Astronomy',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Astronomy'), findsOneWidget);
      expect(find.text('Space'), findsNothing);
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Astronomy',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('A collection with this name already exists.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('rapid query changes discard stale responses', (tester) async {
    final engine = FakeEngine();
    final old = Completer<Json>();
    engine.delays['old'] = old;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(engine)],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('NASA'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'old');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'new');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    old.complete({
      'results': [
        {
          'provider': 'nasa',
          'id': 'old',
          'title': 'Stale result',
          'source_url': 'https://images.nasa.gov/details/old',
          'download_allowed': false,
        },
      ],
      'errors': [],
      'next_pages': <String, dynamic>{},
    });
    await tester.pumpAndSettle();
    expect(find.text('Stale result'), findsNothing);
    expect(engine.calls, ['nasa:old:1', 'nasa:new:1']);
    expect(engine.cancelled, isNotEmpty);
  });
  testWidgets('safe-only preferences reach the actual search contract', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'safeOnly': false});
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
    expect(find.text('Unrated and mature results allowed'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'moon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(engine.safeModes, [false]);
  });
  testWidgets('history is opt-in and private mode prevents new saved queries', (
    tester,
  ) async {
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
    await tester.enterText(find.byType(TextField), 'private-moon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getStringList('queryHistory'),
      isNull,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final privateToggle = find.widgetWithText(SwitchListTile, 'Private search');
    await tester.scrollUntilVisible(privateToggle, 350);
    await tester.ensureVisible(privateToggle);
    await tester.pumpAndSettle();
    await tester.tap(privateToggle);
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('privateSearch'),
      false,
    );
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NASA'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'public-moon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getStringList('queryHistory'),
      ['public-moon'],
    );
  });
  testWidgets('local history can be filtered without querying a provider', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: SearchHistoryDialog(queries: ['Moon', 'Forest'])),
    );
    await tester.enterText(find.byType(TextField), 'MOON');
    await tester.pumpAndSettle();
    expect(find.text('Moon'), findsOneWidget);
    expect(find.text('Forest'), findsNothing);
  });
  testWidgets(
    'chosen collection cover persists and follows collection rename',
    (tester) async {
      final first = {
        'provider': 'artic',
        'id': '1',
        'title': 'First saved',
        'source_url': 'https://www.artic.edu/artworks/1',
      };
      final second = {...first, 'id': '2', 'title': 'Second saved'};
      SharedPreferences.setMockInitialValues({
        'favorites': [jsonEncode(first), jsonEncode(second)],
        'collections': jsonEncode({
          'Space': ['artic:1', 'artic:2'],
        }),
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose cover'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second saved'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('collectionCovers')!)['Space'],
        'artic:2',
      );
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Astronomy',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(jsonDecode(prefs.getString('collectionCovers')!), {
        'Astronomy': 'artic:2',
      });
    },
  );
  testWidgets('reset preferences preserves saved media and local history', (
    tester,
  ) async {
    final item = {
      'provider': 'artic',
      'id': '1',
      'title': 'Saved work',
      'source_url': 'https://www.artic.edu/artworks/1',
    };
    SharedPreferences.setMockInitialValues({
      'performance': true,
      'privateSearch': false,
      'safeOnly': false,
      'cardWidth': 400,
      'queryHistory': ['moon'],
      'favorites': [jsonEncode(item)],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final reset = find.widgetWithText(ListTile, 'Reset preferences');
    await tester.scrollUntilVisible(reset, 350);
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('performance'), false);
    expect(prefs.getBool('safeOnly'), true);
    expect(prefs.getBool('privateSearch'), true);
    expect(prefs.getInt('cardWidth'), 260);
    expect(prefs.getStringList('queryHistory'), ['moon']);
    expect(prefs.getStringList('favorites'), hasLength(1));
  });
  testWidgets(
    'local filter controls reach presentation without a new provider query',
    (tester) async {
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
      await tester.tap(find.text('Local filters'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Minimum width in pixels');
      await tester.scrollUntilVisible(
        field,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, '1024');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(engine.presentations.last['min_width'], 1024);
      expect(engine.calls, isEmpty);
      expect(find.text('Local filters (1)'), findsOneWidget);
    },
  );
}
