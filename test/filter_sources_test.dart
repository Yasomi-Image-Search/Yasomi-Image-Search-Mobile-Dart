import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

void main() {
  final wide = <String, dynamic>{
    'provider': 'openverse',
    'id': 'wide',
    'title': 'Wide source',
    'width': 1920,
    'height': 1080,
    'author': 'Wide creator',
    'source_url': 'https://example.org/wide',
    'license': 'CC0',
  };
  final narrow = <String, dynamic>{
    'provider': 'wikimedia',
    'id': 'narrow',
    'title': 'Narrow source',
    'width': 800,
    'height': 600,
    'author': 'Narrow creator',
    'source_url': 'https://example.org/narrow',
    'license': 'CC0',
  };
  final grouped = <String, dynamic>{
    ...wide,
    '_sources': [wide, narrow],
    '_matching_source_keys': ['openverse:wide'],
  };
  test('canonical source keys qualify cards without deleting attribution', () {
    expect(matchingDisplaySources(grouped, filtersActive: true), [wide]);
    expect(grouped['_sources'], [wide, narrow]);
    final oldResponse = {...grouped}..remove('_matching_source_keys');
    expect(matchingDisplaySources(oldResponse, filtersActive: true), [wide]);
    expect(matchingDisplaySources(oldResponse, filtersActive: false), [
      wide,
      narrow,
    ]);
  });
  for (final mode in ['grouped', 'tabs', 'side_by_side']) {
    testWidgets(
      '$mode shows qualified cards and preserves every source credit',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaGrid(
                items: [grouped],
                favorite: (_) {},
                saved: const {},
                presentation: mode,
                filtersActive: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wide source'), findsOneWidget);
        expect(find.text('Narrow source'), findsNothing);
        expect(find.text('wikimedia'), findsNothing);
        final card = tester.widget<MediaGrid>(find.byType(MediaGrid).last);
        expect(card.items.single['_sources'], [wide, narrow]);
        await tester.pumpWidget(
          MaterialApp(home: MediaViewer(item: card.items.single)),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('2 original sources'));
        await tester.tap(find.text('2 original sources'));
        await tester.pumpAndSettle();
        expect(find.text('openverse · Wide creator'), findsOneWidget);
        expect(find.text('wikimedia · Narrow creator'), findsOneWidget);
      },
    );
  }
}
