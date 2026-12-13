import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/content_reporting.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'media_context_menu_test.dart' show harness, menuMedia, rightClick;
import 'widget_test.dart' show FakeEngine;

void main() {
  final launches = <MethodCall>[];
  var available = true;
  setUp(() {
    launches.clear();
    available = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          (call) async {
            if (call.method == 'launch' || call.method == 'launchUrl') {
              launches.add(call);
              return available;
            }
            return true;
          },
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          null,
        );
  });

  test('report links require bounded public HTTPS source pages', () {
    expect(
      reportingSource('https://www.artic.edu/artworks/1')?.host,
      'www.artic.edu',
    );
    for (final value in [
      null,
      'javascript:alert(1)',
      'http://example.org/1',
      'https://127.0.0.1/x',
      'https://user:password@example.org/x',
      'https://example.org/' + 'x' * 4096,
    ]) {
      expect(reportingSource(value), isNull);
    }
  });

  Future<void> viewer(
    WidgetTester tester,
    Json item, {
    List<Json> gallery = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [engineProvider.overrideWithValue(FakeEngine())],
        child: MaterialApp(
          home: MediaViewer(item: item, gallery: gallery),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'viewer report opens only the confirmed current source in the external browser',
    (tester) async {
      final first = menuMedia();
      final second = {
        ...first,
        'id': '2',
        'source_url': 'https://www.artic.edu/artworks/2',
      };
      await viewer(tester, first, gallery: [first, second]);
      await tester.tap(find.byTooltip('Next image'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Report content'));
      await tester.tap(find.text('Report content'));
      await tester.pumpAndSettle();
      expect(find.text('Report at source'), findsOneWidget);
      expect(
        find.textContaining('Yasomi does not submit a report.'),
        findsOneWidget,
      );
      expect(find.text(second['source_url'] as String), findsOneWidget);
      expect(launches, isEmpty);
      await tester.tap(find.text('Open source to report'));
      await tester.pumpAndSettle();
      expect(launches, hasLength(1));
      expect((launches.single.arguments as Map)['url'], second['source_url']);
      expect((launches.single.arguments as Map)['useWebView'], isFalse);
      expect(find.text('Report submitted'), findsNothing);
    },
  );

  testWidgets(
    'context menu reporting can be cancelled without browser or storage actions',
    (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(
        harness(menuMedia(), (name, _) => actions.add(name)),
      );
      await tester.pumpAndSettle();
      await rightClick(tester);
      await tester.tap(find.text('Report content at source'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(launches, isEmpty);
      expect(actions, isEmpty);
      expect(find.text('Report at source'), findsNothing);
    },
  );

  testWidgets(
    'long press exposes reporting and browser failure remains an error',
    (tester) async {
      available = false;
      await tester.pumpWidget(harness(menuMedia(), (_, _) {}));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Context fixture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Report content at source'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open source to report'));
      await tester.pumpAndSettle();
      expect(launches, hasLength(1));
      expect(
        find.text('The original site could not be opened.'),
        findsOneWidget,
      );
      expect(find.text('Report submitted'), findsNothing);
    },
  );

  testWidgets('unsafe source disables reporting in viewer and media menu', (
    tester,
  ) async {
    final item = {...menuMedia(), 'source_url': 'javascript:invalid'};
    await viewer(tester, item);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Report content'))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(harness(item, (_, _) {}));
    await tester.pumpAndSettle();
    await rightClick(tester);
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.widgetWithText(
              PopupMenuItem<String>,
              'Report content at source',
            ),
          )
          .enabled,
      isFalse,
    );
    expect(launches, isEmpty);
  });
}
