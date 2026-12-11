import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'library_snapshot_test.dart' as fixture;
import 'widget_test.dart' show FakeEngine;

void main() {
  testWidgets(
    'long single-source attribution is fully selectable and scrollable without hiding media actions',
    (tester) async {
      final credit =
          '${'Creator and license conditions must remain visible.\n' * 80}END-OF-FULL-ATTRIBUTION';
      final item = {...fixture.media('credits'), 'attribution': credit};
      var favorites = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(FakeEngine())],
          child: MaterialApp(
            home: MediaViewer(item: item, favorite: (_) => favorites++),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Read full attribution'));
      await tester.tap(find.byTooltip('Read full attribution'));
      await tester.pumpAndSettle();
      expect(find.text('Full attribution'), findsOneWidget);
      final full = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(full.data, credit);
      expect(full.maxLines, isNull);
      final pane = find.ancestor(
        of: find.byType(SelectableText),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(pane, const Offset(0, -600));
      await tester.pumpAndSettle();
      final scrolling = tester.state<ScrollableState>(
        find.descendant(of: pane, matching: find.byType(Scrollable)).first,
      );
      expect(scrolling.position.pixels, greaterThan(0));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Toggle favorite'));
      await tester.tap(find.text('Toggle favorite'));
      await tester.pumpAndSettle();
      expect(favorites, 1);
    },
  );
}
