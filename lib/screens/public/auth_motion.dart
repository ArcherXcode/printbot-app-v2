import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../ui/ui.dart';

/// A sign-up step's fields: moving on slides the next step in from the right (back: from the left) as it fades in, and
/// the form scrolls back to the top so the new step's title shows. The old step goes at once, so a step's fields (and
/// their focus nodes) are never on screen twice. Instant with Reduce Motion.
class StepSwitcher extends StatefulWidget {
  const StepSwitcher({super.key, required this.step, required this.child});
  final int step;
  final Widget child;

  @override
  State<StepSwitcher> createState() => _StepSwitcherState();
}

class _StepSwitcherState extends State<StepSwitcher> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);
  late final _curve = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  bool _forward = true;

  @override
  void didUpdateWidget(StepSwitcher old) {
    super.didUpdateWidget(old);
    if (widget.step == old.step) return;
    _forward = widget.step > old.step;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position != null && position.pixels > position.minScrollExtent) {
        position.animateTo(position.minScrollExtent, duration: Motion.of(context, const Duration(milliseconds: 300)), curve: Motion.ease);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _curve,
        child: SlideTransition(
          position: Tween(begin: Offset(_forward ? 0.08 : -0.08, 0), end: Offset.zero).animate(_curve),
          child: KeyedSubtree(key: ValueKey(widget.step), child: widget.child),
        ),
      );
}

/// After the next frame (once a new error is laid out), scrolls the screen up so [key]'s widget (a refused field, an
/// error banner) sits just below the status bar, if it is above the visible part. Fields further down are left alone.
void revealAboveSoon(GlobalKey key, {double margin = 24}) =>
    WidgetsBinding.instance.addPostFrameCallback((_) => revealAbove(key.currentContext, margin: margin));

/// Scrolls the screen up so [target] sits [margin] below the status bar, if it is above the visible part.
void revealAbove(BuildContext? target, {double margin = 24}) {
  if (target == null || !target.mounted) return;
  final box = target.findRenderObject();
  final scrollable = Scrollable.maybeOf(target);
  if (box == null || scrollable == null) return;
  final viewport = RenderAbstractViewport.maybeOf(box);
  if (viewport == null) return;
  final position = scrollable.position;
  final top = viewport.getOffsetToReveal(box, 0).offset - MediaQuery.viewPaddingOf(target).top - margin;
  if (position.pixels <= top) return;
  position.animateTo(
    top.clamp(position.minScrollExtent, position.maxScrollExtent),
    duration: Motion.of(target, const Duration(milliseconds: 300)),
    curve: Motion.ease,
  );
}

/// Upper-cases as you type (IFSC, SWIFT, GSTIN, PAN), like the Expo fields' `value.toUpperCase()`.
class UpperCaseFormatter extends TextInputFormatter {
  const UpperCaseFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) => newValue.copyWith(text: newValue.text.toUpperCase());
}
