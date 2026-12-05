import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

class FakeEngine extends Engine {
  @override
  Future<List<Json>> present(
    List<Json> results,
    String query,
    String ordering,
    List<String> providerOrder, {
    Json filters = const {},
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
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
  testWidgets('browser-only provider does not pretend to search', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: const YasomiApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pinterest'));
    await tester.pumpAndSettle();
    expect(find.text('Open provider'), findsOneWidget);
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
      await tester.enterText(find.byType(TextField), 'Space');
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
      await tester.enterText(find.byType(TextField), 'Astronomy');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Astronomy'), findsOneWidget);
      expect(find.text('Space'), findsNothing);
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
    expect(find.text('Unrated content enabled'), findsOneWidget);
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
      await tester.enterText(find.byType(TextField), 'Astronomy');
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
