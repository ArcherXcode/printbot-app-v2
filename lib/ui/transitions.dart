import 'package:flutter/material.dart';

import 'foundation.dart';

/// Page transitions for pushed screens: the new screen slides in from the right edge with a fade while the one
/// below drifts left and dims a little (300 ms, ease-out; reversed on back). Instant with Reduce Motion.
class PbPageTransitionsBuilder extends PageTransitionsBuilder {
  const PbPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 260);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (Motion.reduced(context)) return child;
    final incoming = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final outgoing = CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    if (route.fullscreenDialog) {
      // Modal screens ("Choose pages", "Get help") rise from the bottom like a sheet.
      return SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(incoming), child: child);
    }
    return SlideTransition(
      position: Tween(begin: Offset.zero, end: const Offset(-0.25, 0)).animate(outgoing),
      child: DecoratedBoxTransition(
        decoration: DecorationTween(begin: const BoxDecoration(), end: const BoxDecoration(color: Color(0x14121826))).animate(outgoing),
        position: DecorationPosition.foreground,
        child: SlideTransition(
          position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(incoming),
          child: FadeTransition(opacity: Tween<double>(begin: 0.6, end: 1).animate(incoming), child: child),
        ),
      ),
    );
  }
}

/// Swaps content (loading → loaded, a step's body): the old content goes at once and the new one fades and lifts in. The
/// two are never on screen together: a loader fading out over data that is already there looks like a mistake, and its
/// height pushed whatever comes below it down.
class SmoothSwitcher extends StatelessWidget {
  const SmoothSwitcher({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, _) => Stack(alignment: Alignment.topCenter, children: [?current]),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(animation), child: child),
        ),
        child: child,
      );
}

/// SizeTransition that doesn't clip once it's done: grows (or shrinks) its child's height with [sizeFactor], clipped
/// while it moves, and leaves it unclipped at full size, so a card's shadow isn't cut off flat after an AnimatedSwitcher
/// has finished (it keeps its transition wrapped around the child). Full size and unclipped with Reduce Motion. The
/// widget tree stays the same at every value, so the child keeps its state.
class SizeReveal extends StatelessWidget {
  const SizeReveal({super.key, required this.sizeFactor, required this.child, this.alignment = Alignment.topCenter});
  final Animation<double> sizeFactor;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return AnimatedBuilder(
      animation: sizeFactor,
      child: child,
      builder: (context, child) {
        final value = reduced ? 1.0 : sizeFactor.value.clamp(0.0, 1.0);
        return ClipRect(
          clipBehavior: value >= 1 ? Clip.none : Clip.hardEdge,
          child: Align(alignment: alignment, heightFactor: value, child: child),
        );
      },
    );
  }
}
