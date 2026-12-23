import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'containers.dart';
import 'foundation.dart';

enum ToastKind { success, error, info }

class ToastMessage {
  ToastMessage(this.id, this.kind, this.title, this.description);
  final int id;
  final ToastKind kind;
  final String title;
  final String? description;
}

/// The global toast queue (expoPrintbotApp components/ToastHost.tsx + lib/store/ui-store.ts): bottom of the screen,
/// 3.5 s (5 s for errors), tap to dismiss, with the matching haptic.
abstract final class Toasts {
  static final queue = ValueNotifier<List<ToastMessage>>(const []);
  static int _next = 0;

  static void show(ToastKind kind, String title, {String? description}) {
    final toast = ToastMessage(_next++, kind, title, description);
    queue.value = [...queue.value, toast].length > 3 ? [...queue.value.skip(1), toast] : [...queue.value, toast];
    switch (kind) {
      case ToastKind.success:
        Haptics.success();
      case ToastKind.error:
        Haptics.error();
      case ToastKind.info:
        break;
    }
    Timer(kind == ToastKind.error ? const Duration(seconds: 5) : const Duration(milliseconds: 3500), () => dismiss(toast.id));
  }

  static void success(String title, {String? description}) => show(ToastKind.success, title, description: description);
  static void error(String title, {String? description}) => show(ToastKind.error, title, description: description);
  static void info(String title, {String? description}) => show(ToastKind.info, title, description: description);

  static void dismiss(int id) => queue.value = queue.value.where((t) => t.id != id).toList();
}

/// Draws the queue above everything (put in MaterialApp.builder). `bottomOffset` clears the tab bar (88 pt).
class ToastHost extends StatelessWidget {
  const ToastHost({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(children: [
        child,
        ValueListenableBuilder<List<ToastMessage>>(
          valueListenable: Toasts.queue,
          builder: (context, toasts, _) => Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.viewPaddingOf(context).bottom + 88,
            child: IgnorePointer(
              ignoring: toasts.isEmpty,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final toast in toasts) Padding(padding: const EdgeInsets.only(top: 8), child: _ToastCard(key: ValueKey(toast.id), toast: toast)),
              ]),
            ),
          ),
        ),
      ]);
}

class _ToastCard extends StatelessWidget {
  const _ToastCard({super.key, required this.toast});
  final ToastMessage toast;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (tone, icon) = switch (toast.kind) {
      ToastKind.error => (TileTone.danger, LucideIcons.circle_exclamation_point),
      ToastKind.success => (TileTone.success, LucideIcons.circle_check),
      ToastKind.info => (TileTone.brand, LucideIcons.info),
    };
    return FadeSlideIn(
      offset: 12,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Material(
          type: MaterialType.transparency,
          child: Semantics(
            liveRegion: true,
            container: true,
            label: '${toast.title}. ${toast.description ?? ''}',
            hint: 'Tap to dismiss',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => Toasts.dismiss(toast.id),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(context.radii.card),
                  boxShadow: Depth.overlayShadow(context),
                  border: context.isDark ? Border.all(color: p.borderStrong) : null,
                ),
                child: Row(children: [
                  IconTile(icon, tone: tone, size: 32, iconSize: 18),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      PbText(toast.title, variant: TextVariant.subheadStrong),
                      if (toast.description != null) ...[const SizedBox(height: 2), PbText(toast.description!, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 4)],
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Success moment: a disc that grows in, a check drawn stroke by stroke and one soft halo that fades out — no bounce,
/// no confetti (§3.6). Plays once with a success haptic; a static check with Reduce Motion.
class SuccessCheck extends StatefulWidget {
  const SuccessCheck({super.key, this.size = 96, this.discColor, this.checkColor, this.haloColor, this.haptic = true});
  final double size;
  final Color? discColor, checkColor, haloColor;
  final bool haptic;

  @override
  State<SuccessCheck> createState() => _SuccessCheckState();
}

class _SuccessCheckState extends State<SuccessCheck> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
    if (widget.haptic) Future.delayed(const Duration(milliseconds: 250), Haptics.success);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final disc = CurvedAnimation(parent: _controller, curve: const Interval(0, 0.35, curve: Curves.easeOutCubic));
    final check = CurvedAnimation(parent: _controller, curve: const Interval(0.25, 0.7, curve: Curves.easeOutCubic));
    final halo = CurvedAnimation(parent: _controller, curve: const Interval(0.3, 1, curve: Curves.easeOut));
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.size * 1.6,
        height: widget.size * 1.6,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => Stack(alignment: Alignment.center, children: [
            Opacity(
              opacity: (1 - halo.value) * 0.5,
              child: Container(
                width: widget.size * (1 + 0.5 * halo.value),
                height: widget.size * (1 + 0.5 * halo.value),
                decoration: BoxDecoration(shape: BoxShape.circle, color: widget.haloColor ?? (widget.discColor ?? p.surface).withValues(alpha: 0.35)),
              ),
            ),
            Opacity(
              opacity: disc.value,
              child: Transform.scale(
                scale: 0.7 + 0.3 * disc.value,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(color: widget.discColor ?? p.surface, shape: BoxShape.circle),
                  child: CustomPaint(painter: _CheckPainter(progress: check.value, color: widget.checkColor ?? p.accent)),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final s = size.width;
    final path = Path()
      ..moveTo(s * 0.3, s * 0.52)
      ..lineTo(s * 0.44, s * 0.66)
      ..lineTo(s * 0.71, s * 0.38);
    final metric = path.computeMetrics().first;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.07
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.progress != progress || old.color != color;
}

/// Shakes its child sideways when [trigger] changes (a wrong code, a refused form): three short swings that settle,
/// 360 ms, with an error haptic. Still with Reduce Motion (the message carries the meaning).
class Shake extends StatefulWidget {
  const Shake({super.key, required this.trigger, required this.child, this.distance = 8});
  final Object? trigger;
  final Widget child;
  final double distance;

  @override
  State<Shake> createState() => _ShakeState();
}

class _ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  @override
  void didUpdateWidget(Shake old) {
    super.didUpdateWidget(old);
    if (widget.trigger != old.trigger && widget.trigger != null) {
      Haptics.error();
      if (!Motion.reduced(context)) _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) {
          final t = _controller.value;
          final dx = math.sin(t * math.pi * 6) * widget.distance * (1 - t);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
      );
}

/// Staggered entrance for a list's items (each fades and lifts 8 pt, 30 ms apart, the first 8 only).
class StaggeredIn extends StatelessWidget {
  const StaggeredIn({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeSlideIn(delay: Duration(milliseconds: 30 * math.min(index, 8)), child: child);
}
