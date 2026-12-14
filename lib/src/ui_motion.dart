import 'package:material_ui/material_ui.dart';

/// A short desktop route reveal; the OS or app reduced-motion choice is immediate.
class DiscoveryPageTransition extends PageTransitionsBuilder {
  const DiscoveryPageTransition();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final reveal = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: reveal,
      child: SlideTransition(
        position: reveal.drive(
          Tween(begin: const Offset(0, 0.025), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}
