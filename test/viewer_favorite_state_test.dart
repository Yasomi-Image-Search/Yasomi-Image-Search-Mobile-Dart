import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/library_snapshot.dart';

import 'library_snapshot_test.dart' as fixture;
import 'widget_test.dart' show FakeEngine;

Future<dynamic> openViewer(
  WidgetTester tester,
  List<Json> saved,
  Json item,
) async {
  SharedPreferences.setMockInitialValues({
    'favorites': saved.map(jsonEncode).toList(),
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [engineProvider.overrideWithValue(FakeEngine())],
      child: const YasomiApp(),
    ),
  );
  await tester.pumpAndSettle();
  final dynamic app = tester.state(find.byType(YasomiApp));
  unawaited(
    Navigator.of(tester.element(find.byType(NavigationBar))).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MediaViewer(
          item: item,
          favorite: (media) => app.favorite(media),
          isSaved: (media) => app.isFavorite(media) as bool,
          favoriteError: () => app.storageError as String?,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

void main() {
  testWidgets(
    'grid forwards committed favorite membership and rejection details to its viewer',
    (tester) async {
      final item = fixture.media('grid');
      final saved = <String>{};
      var reject = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: MaterialApp(
            home: Scaffold(
              body: MediaGrid(
                items: [item],
                saved: saved,
                isSaved: (media) => saved.contains(media['id']),
                favoriteError: () =>
                    reject ? 'The library rejected this fixture change.' : null,
                favorite: (media) {
                  if (reject) {
                    return;
                  }
                  if (!saved.remove(media['id'])) {
                    saved.add(media['id'] as String);
                  }
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work grid'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save favorite'));
      await tester.pumpAndSettle();
      expect(saved, {'grid'});
      expect(find.text('Remove favorite'), findsOneWidget);
      await tester.tap(find.text('Remove favorite'));
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      reject = true;
      await tester.tap(find.text('Save favorite'));
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      expect(find.text('Save favorite'), findsOneWidget);
      expect(
        find.text('The library rejected this fixture change.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'viewer favorite label and feedback follow committed app membership',
    (tester) async {
      final item = fixture.media('viewer');
      final dynamic app = await openViewer(tester, [], item);
      expect(find.text('Save favorite'), findsOneWidget);
      await tester.ensureVisible(find.text('Save favorite'));
      await tester.tap(find.text('Save favorite'));
      await tester.pumpAndSettle();
      expect(app.isFavorite(item), isTrue);
      expect(find.text('Remove favorite'), findsOneWidget);
      expect(find.widgetWithIcon(TextButton, Icons.favorite), findsOneWidget);
      expect(find.text('Saved to favorites.'), findsOneWidget);
      await tester.tap(find.text('Remove favorite'));
      await tester.pumpAndSettle();
      expect(app.isFavorite(item), isFalse);
      expect(find.text('Save favorite'), findsOneWidget);
      expect(find.text('Removed from favorites.'), findsOneWidget);
    },
  );

  testWidgets(
    'actual aggregate budget rejection remains unsaved and explains failure in the viewer',
    (tester) async {
      final saved = List<Json>.generate(
        480,
        (i) => fixture.media('$i', description: 'x' * 16000),
      );
      final candidate = {
        ...fixture.media('candidate'),
        '_sources': List<Json>.generate(
          100,
          (i) => fixture.media('alternate-$i', description: 'x' * 8000),
        ),
      };
      expect(permittedLibraryMedia(candidate), isTrue);
      expect(
        publicLibrarySnapshot(fixture.snapshot(saved))['favorites'],
        hasLength(480),
      );
      expect(
        () => publicLibrarySnapshot(fixture.snapshot([...saved, candidate])),
        throwsFormatException,
      );
      final dynamic app = await openViewer(tester, saved, candidate);
      final before = jsonEncode(app.librarySnapshot());
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getStringList('favorites');
      await tester.ensureVisible(find.text('Save favorite'));
      await tester.tap(find.text('Save favorite'));
      await tester.pumpAndSettle();
      expect(app.isFavorite(candidate), isFalse);
      expect(find.text('Save favorite'), findsOneWidget);
      expect(find.textContaining('8 MiB'), findsOneWidget);
      expect(find.widgetWithIcon(TextButton, Icons.favorite), findsNothing);
      expect(jsonEncode(app.librarySnapshot()), before);
      expect(preferences.getStringList('favorites'), stored);
    },
  );
}
