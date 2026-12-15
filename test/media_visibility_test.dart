import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/media.dart';

void main() {
  testWidgets(
    'actual scrolling releases hidden GIF codecs and returning restores playback',
    (tester) async {
      final controller = ScrollController();
      final bytes = File('test/fixtures/two-frame.gif').readAsBytesSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 240,
              height: 160,
              child: SingleChildScrollView(
                controller: controller,
                child: Column(
                  children: List.generate(
                    4,
                    (i) => SizedBox(
                      width: 240,
                      height: 100,
                      child: BoundedMedia(
                        key: ValueKey('preview-$i'),
                        bytes: bytes,
                        size: 120,
                        fit: BoxFit.contain,
                        animatePreview: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final dynamic first = tester.state(
        find.byKey(const ValueKey('preview-0')),
      );
      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 40 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        final states = List<dynamic>.generate(
          4,
          (i) => tester.state(find.byKey(ValueKey('preview-$i'))),
        );
        expect(
          ready(),
          true,
          reason:
              'slots=${decodeBudget.active}/${decodeBudget.waiting}, players=${previewPlaybackBudget.active}; '
              '${states.map((s) => 'visible=${s.inViewport}, busy=${s.busy}, failed=${s.failed}, codec=${s.codec != null}, playing=${s.playing}').join('; ')}',
        );
      }

      await waitFor(
        () => first.codec != null && previewPlaybackBudget.active == 2,
      );
      expect(controller.hasClients, true);
      controller.jumpTo(200);
      await tester.pump();
      final dynamic third = tester.state(
        find.byKey(const ValueKey('preview-2')),
      );
      await waitFor(
        () => third.codec != null && previewPlaybackBudget.active == 2,
      );
      expect(controller.offset, 200);
      expect(first.codec, null);
      expect(first.image, isNotNull);
      expect(first.playing, false);
      final frozen = first.image;
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      expect(first.image, same(frozen));
      controller.jumpTo(0);
      await tester.pump();
      await waitFor(() => first.codec != null && first.playing == true);
      expect(third.codec, null);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      // Pumping fake time alone does not deliver native codec callbacks.
      for (var i = 0; i < 40 && decodeBudget.active > 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      controller.dispose();
      expect(decodeBudget.active, 0);
      expect(decodeBudget.waiting, 0);
      expect(previewPlaybackBudget.active, 0);
      expect(tester.takeException(), null);
    },
  );
  testWidgets('loading skeleton fits compact avatar and panorama bounds', (
    tester,
  ) async {
    for (final size in [const Size(32, 32), const Size(300, 24)]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.fromSize(size: size, child: const MediaSkeleton()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Loading image preview'), findsOneWidget);
      expect(tester.takeException(), null);
    }
  });
}
