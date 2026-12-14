import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/ui_motion.dart';
import 'package:yasomi_mobile/src/media.dart';

void main() {
  testWidgets(
    'desktop page reveal respects reduced motion and finite skeleton settles',
    (tester) async {
      for (final reduced in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Builder(
                builder: (context) => SizedBox(
                  key: const Key('transition'),
                  child: const DiscoveryPageTransition().buildTransitions<void>(
                    MaterialPageRoute<void>(builder: (_) => const SizedBox()),
                    context,
                    const AlwaysStoppedAnimation(0.5),
                    const AlwaysStoppedAnimation(0),
                    const MediaSkeleton(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final transitions = find.descendant(
          of: find.byKey(const Key('transition')),
          matching: find.byType(SlideTransition),
        );
        expect(transitions, reduced ? findsNothing : findsOneWidget);
        expect(find.bySemanticsLabel('Loading image preview'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
