import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'foundation.dart';

enum SwipeTone { accent, success, danger, neutral }

class SwipeAction {
  const SwipeAction({required this.label, required this.tone, required this.onPressed});
  final String label;
  final SwipeTone tone;
  final VoidCallback onPressed;
}

/// Trailing swipe actions on a list row (expoPrintbotApp components/ui/SwipeActions.tsx, RNGH ReanimatedSwipeable with
/// friction 2, a 48 pt right threshold and no overshoot): shop Accept / Reject, admin Approve. The same actions are always
/// reachable without swiping (the row's action or its detail screen), so swipe is a shortcut; screen readers get them
/// as custom actions.
///
/// The row follows the finger at half speed and opens when, on release, the drag (plus a little of the fling) passes
/// 48 pt; an open row closes the same way. Tapping an action closes the row first; tapping the open row closes it.
/// Each action is at least 88 pt wide. [card] rows (inset cards) reveal rounded tiles inside the gutter, behind the
/// card, so its shadow and corners still show; plain rows are clipped to their bounds.
class SwipeActions extends StatefulWidget {
  const SwipeActions({super.key, required this.actions, required this.child, this.enabled = true, this.card = false});
  final List<SwipeAction> actions;
  final Widget child;
  final bool enabled, card;

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<SwipeActions> with SingleTickerProviderStateMixin {
  static const _friction = 2.0;
  static const _threshold = 48.0;

  /// RNGH's DRAG_TOSS: how much of the release velocity counts towards the threshold.
  static const _toss = 0.05;

  // How far the row is moved to the left, in logical pixels (0 = closed).
  late final _offset = AnimationController.unbounded(vsync: this);
  double _dragStart = 0, _drag = 0;
  bool _startedOpen = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  List<double> _widths(BuildContext context) {
    final style = PbText.styleOf(context, TextVariant.subheadStrong);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8);
    final min = widget.card ? 80.0 : 88.0;
    return [
      for (final action in widget.actions)
        () {
          final painter = TextPainter(text: TextSpan(text: action.label, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
          final width = painter.width + 32;
          painter.dispose();
          return width < min ? min : width;
        }(),
    ];
  }

  double _reveal(List<double> widths) {
    final sum = widths.fold<double>(0, (total, w) => total + w);
    // Card rows: 8 pt gaps between the tiles and between the card and the first tile; the last tile sits on the gutter.
    return widget.card ? sum + 8 * (widths.length - 1) + 8 : sum;
  }

  void _settle(double target) {
    if (Motion.reduced(context)) {
      _offset.value = target;
      return;
    }
    _offset.animateTo(target, duration: const Duration(milliseconds: 200), curve: Motion.ease);
  }

  void close() => _settle(0);

  Color _fill(BuildContext context, SwipeTone tone) {
    final p = context.pb;
    return switch (tone) {
      SwipeTone.success => p.successPressed,
      SwipeTone.danger => p.danger,
      SwipeTone.accent => p.accent,
      SwipeTone.neutral => p.textTertiary,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.actions.isEmpty) return widget.child;
    final widths = _widths(context);
    final reveal = _reveal(widths);
    final tiles = <Widget>[
      for (var i = 0; i < widget.actions.length; i++) ...[
        if (i > 0 && widget.card) const SizedBox(width: 8),
        _ActionTile(
          action: widget.actions[i],
          width: widths[i],
          color: _fill(context, widget.actions[i].tone),
          radius: widget.card ? context.radii.card : 0,
          onPressed: () {
            Haptics.tap();
            close();
            widget.actions[i].onPressed();
          },
        ),
      ],
    ];
    final body = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) {
        _offset.stop();
        _dragStart = _offset.value;
        _drag = 0;
        _startedOpen = _offset.value > reveal / 2;
      },
      onHorizontalDragUpdate: (details) {
        _drag += details.delta.dx;
        _offset.value = (_dragStart - _drag / _friction).clamp(0, reveal);
      },
      onHorizontalDragEnd: (details) {
        // ReanimatedSwipeable's release rule: the drag plus a little of the fling, at half speed, against 48 pt.
        final travel = (_drag + _toss * (details.primaryVelocity ?? 0)) / _friction;
        final open = _startedOpen ? travel < _threshold : travel < -_threshold;
        _settle(open ? reveal : 0);
      },
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) {
          final offset = _offset.value;
          return Stack(clipBehavior: Clip.none, children: [
            if (offset > 0)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.only(right: widget.card ? 16 : 0),
                  child: Row(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.stretch, children: tiles),
                ),
              ),
            Transform.translate(
              offset: Offset(-offset, 0),
              // Open: a tap on the row closes it instead of opening the row.
              child: offset > 0.5 ? GestureDetector(behavior: HitTestBehavior.opaque, onTap: close, child: AbsorbPointer(child: child)) : child,
            ),
          ]);
        },
      ),
    );
    return Semantics(
      customSemanticsActions: {for (final action in widget.actions) CustomSemanticsAction(label: action.label): action.onPressed},
      child: widget.card ? body : ClipRect(child: body),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action, required this.width, required this.color, required this.radius, required this.onPressed});
  final SwipeAction action;
  final double width, radius;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Pressable(
        semanticLabel: action.label,
        excludeChildSemantics: true,
        onPressed: onPressed,
        builder: (context, pressed) => AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: pressed ? 0.8 : 1,
          child: Container(
            width: width,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius)),
            child: PbText(action.label, variant: TextVariant.subheadStrong, tone: TextTone.onAccent, maxLines: 1),
          ),
        ),
      );
}
