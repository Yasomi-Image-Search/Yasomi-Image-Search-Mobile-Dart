import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'widget_test.dart' show FakeEngine;

Json menuMedia() => {
  'provider': 'artic',
  'id': '1',
  'title': 'Context fixture',
  'source_url': 'https://www.artic.edu/artworks/1',
  'author': 'Reported creator',
  'license': 'CC0',
  'attribution': 'Retain this credit',
  'download_allowed': true,
};

Widget harness(Json media, void Function(String, Json) action) => ProviderScope(
  overrides: [engineProvider.overrideWithValue(FakeEngine())],
  child: MaterialApp(
    home: Scaffold(
      body: MediaGrid(
        items: [media],
        saved: const {},
        favorite: (item) => action('favorite', item),
        collection: (item) => action('collection', item),
        download: (item) => action('download', item),
      ),
    ),
  ),
);

Future<void> rightClick(WidgetTester tester) async {
  final location = tester.getCenter(find.text('Context fixture'));
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await mouse.addPointer(location: location);
  await mouse.down(location);
  await mouse.up();
  await mouse.removePointer();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a preview-only record cannot offer an original download', (
    tester,
  ) async {
    await tester.pumpWidget(harness(menuMedia(), (_, _) {}));
    await tester.pumpAndSettle();
    await rightClick(tester);
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.widgetWithText(PopupMenuItem<String>, 'Download image'),
          )
          .enabled,
      isFalse,
    );
  });

  testWidgets(
    'secondary-click actions retain the selected source and all grouped credits',
    (tester) async {
      final first = {
        ...menuMedia(),
        'original_url': 'https://images.example.org/context.jpg',
      };
      final alternate = {
        ...first,
        'provider': 'wikimedia',
        'id': '2',
        'attribution': 'Alternate full credit',
      };
      final grouped = {
        ...first,
        '_sources': [first, alternate],
      };
      final actions = <String>[];
      await tester.pumpWidget(
        harness(grouped, (action, item) {
          actions.add(action);
          expect(identical(item, grouped), isTrue);
          expect(
            (item['_sources'] as List).map(
              (source) => (source as Json)['attribution'],
            ),
            ['Retain this credit', 'Alternate full credit'],
          );
        }),
      );
      await tester.pumpAndSettle();
      for (final label in [
        'Toggle favorite',
        'Add to collection',
        'Download image',
      ]) {
        await rightClick(tester);
        expect(find.byType(MediaViewer), findsNothing);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(actions, ['favorite', 'collection', 'download']);
    },
  );

  testWidgets(
    'long press offers the real viewer without accidentally opening it',
    (tester) async {
      await tester.pumpWidget(harness(menuMedia(), (_, _) {}));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Context fixture'));
      await tester.pumpAndSettle();
      expect(find.byType(MediaViewer), findsNothing);
      expect(find.text('View image'), findsOneWidget);
      await tester.tap(find.text('View image'));
      await tester.pumpAndSettle();
      expect(find.byType(MediaViewer), findsOneWidget);
      expect(find.text('Toggle favorite'), findsOneWidget);
    },
  );

  testWidgets(
    'private or restricted sources cannot enable storage actions through a menu',
    (tester) async {
      final private = {
        ...menuMedia(),
        'provider': 'pinterest',
        'source_url': 'https://pinterest.com/pin/1',
        'original_url': 'javascript:invalid',
      };
      final actions = <String>[];
      await tester.pumpWidget(
        harness(private, (action, _) => actions.add(action)),
      );
      await tester.pumpAndSettle();
      await rightClick(tester);
      for (final label in [
        'Toggle favorite',
        'Add to collection',
        'Download image',
        'Copy image URL',
      ]) {
        expect(
          tester
              .widget<PopupMenuItem<String>>(
                find.widgetWithText(PopupMenuItem<String>, label),
              )
              .enabled,
          isFalse,
        );
      }
      expect(actions, isEmpty);
    },
  );
}
