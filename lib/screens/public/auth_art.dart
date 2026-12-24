import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../core/theme/app_theme.dart';
import '../../ui/ui.dart';

/// What the picture in the blue space of a signed-out screen is about.
enum AuthScene {
  /// A printed document, a photo and the pickup code: customers, signing in.
  prints,

  /// The shop, a new order and the week's earnings: registering a shop.
  shop,

  /// A shield, a key and a code: two-step codes, passwords.
  security,
}

/// The picture between the top bar and the title of a signed-out screen: three cards on soft rings, drawn in the brand's
/// own colours. It takes the room that is left, gets smaller with it, and fades out when there is too little (a small
/// phone, the keyboard open). The cards rise into place once; nothing moves after that. Decoration only: screen
/// readers skip it.
class AuthArt extends StatefulWidget {
  const AuthArt({super.key, required this.scene});
  final AuthScene scene;

  @override
  State<AuthArt> createState() => _AuthArtState();
}

class _AuthArtState extends State<AuthArt> with SingleTickerProviderStateMixin {
  static const _size = Size(320, 216);
  late final _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _enter.value = 1;
    } else if (_enter.isDismissed) {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  /// One card: from lower down and level, to its place and tilt.
  Widget _place(double delay, {required Offset at, required double tilt, required Widget child}) {
    final t = CurvedAnimation(parent: _enter, curve: Interval(delay, math.min(1, delay + 0.6), curve: Curves.easeOutCubic));
    return AnimatedBuilder(
      animation: t,
      builder: (_, child) => Transform.translate(
        offset: at + Offset(0, 26 * (1 - t.value)),
        child: Transform.rotate(angle: tilt * t.value, child: Opacity(opacity: t.value, child: child)),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (left, centre, right) = switch (widget.scene) {
      AuthScene.prints => (const _Photo(), const _Document(), const _PickupCode()),
      AuthScene.shop => (const _NewOrder(), const _Shop(), const _Earnings()),
      AuthScene.security => (const _KeyCard(), const _Shield(), const _Code()),
    };
    return ExcludeSemantics(
      child: IgnorePointer(
        child: LayoutBuilder(builder: (context, constraints) {
          final height = constraints.maxHeight;
          final shown = ((height - 88) / 14).clamp(0.0, 1.0);
          if (shown == 0) return const SizedBox.shrink();
          final scale = math.min(1.2, math.min((height - 12) / _size.height, constraints.maxWidth / _size.width));
          return Opacity(
            opacity: shown,
            child: ClipRect(
              child: CustomPaint(
                painter: _Rings(p.onBrand),
                child: Center(
                  child: Transform.scale(
                    scale: scale,
                    child: OverflowBox(
                      minWidth: _size.width,
                      maxWidth: _size.width,
                      minHeight: _size.height,
                      maxHeight: _size.height,
                      // Drawn, not read: the text size setting is for the words around it.
                      child: MediaQuery.withNoTextScaling(
                        child: Stack(alignment: Alignment.center, children: [
                          _place(0.1, at: const Offset(-94, 14), tilt: -0.17, child: left),
                          _place(0.22, at: const Offset(94, 14), tilt: 0.17, child: right),
                          _place(0, at: Offset.zero, tilt: 0, child: centre),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Soft rings around the cards, fading out towards the top and the bottom.
class _Rings extends CustomPainter {
  const _Rings(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    // No edge where the picture's room ends: the rings fade into the plain blue above and below.
    canvas.saveLayer(area, Paint());
    final centre = size.center(Offset.zero);
    for (var i = 0; i < 5; i++) {
      final radius = 84.0 + i * 46;
      canvas.drawCircle(centre, radius, Paint()..color = color.withValues(alpha: 0.028));
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.11 - i * 0.018),
      );
    }
    canvas.drawRect(
      area,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
          stops: [0, 0.3, 0.7, 1],
        ).createShader(area),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Rings old) => old.color != color;
}

/// The card in the middle: white (the surface in dark mode), standing clear of the two behind it.
class _FrontCard extends StatelessWidget {
  const _FrontCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: 128,
        height: 164,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.pb.surface,
          borderRadius: BorderRadius.circular(18),
          border: context.isDark ? Border.all(color: context.pb.borderStrong) : null,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 28, offset: const Offset(0, 12))],
        ),
        child: child,
      );
}

/// The cards beside it: a lighter pane of the brand colour, opaque so the front card's edge stays clean.
class _BackCard extends StatelessWidget {
  const _BackCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Container(
      width: 112,
      height: 132,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Color.alphaBlend(p.onBrand.withValues(alpha: 0.15), p.brandSurface),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.onBrand.withValues(alpha: 0.24)),
      ),
      child: child,
    );
  }
}

/// A line of "text".
class _Line extends StatelessWidget {
  const _Line(this.width, {this.color, this.height = 6});
  final double width, height;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Container(width: width, height: height, decoration: BoxDecoration(color: color ?? context.pb.borderStrong, borderRadius: BorderRadius.circular(height / 2)));
}

Text _label(String text, Color color, {double size = 11, FontWeight weight = FontWeight.w600, double spacing = 0}) =>
    Text(text, maxLines: 1, style: TextStyle(fontFamily: 'Inter', fontSize: size, height: 1.2, fontWeight: weight, letterSpacing: spacing, color: color));

/// A small icon on a tinted square.
class _Glyph extends StatelessWidget {
  const _Glyph(this.icon, {this.size = 36});
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: context.pb.accentSubtle, borderRadius: BorderRadius.circular(size * 0.28)),
        child: Icon(icon, size: size * 0.54, color: context.pb.accentText),
      );
}

class _Document extends StatelessWidget {
  const _Document();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _FrontCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Glyph(LucideIcons.file_text),
        const SizedBox(height: 16),
        _Line(72, color: p.accent, height: 7),
        const SizedBox(height: 10),
        const _Line(96),
        const SizedBox(height: 7),
        const _Line(88),
        const SizedBox(height: 7),
        const _Line(96),
        const Spacer(),
        Row(children: [
          Icon(LucideIcons.circle_check, size: 14, color: p.successText),
          const SizedBox(width: 5),
          Flexible(child: _label('Printed', p.successText)),
        ]),
      ]),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: p.onBrand.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(9)),
            child: Icon(LucideIcons.image, size: 30, color: p.onBrand),
          ),
        ),
        const SizedBox(height: 10),
        _Line(50, color: p.onBrand.withValues(alpha: 0.6)),
      ]),
    );
  }
}

class _PickupCode extends StatelessWidget {
  const _PickupCode();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Icon(LucideIcons.ticket, size: 26, color: p.onBrand),
        const Spacer(),
        _label('Pickup', p.onBrand.withValues(alpha: 0.8), size: 10.5, weight: FontWeight.w500),
        const SizedBox(height: 4),
        _label('482', p.onBrand, size: 18, weight: FontWeight.w700, spacing: 1.6),
        _label('913', p.onBrand, size: 18, weight: FontWeight.w700, spacing: 1.6),
      ]),
    );
  }
}

class _Shop extends StatelessWidget {
  const _Shop();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _FrontCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Glyph(LucideIcons.store, size: 52),
        const SizedBox(height: 16),
        _Line(78, color: p.accent, height: 7),
        const SizedBox(height: 10),
        const _Line(96),
        const Spacer(),
        Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: p.successText, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(child: _label('Open', p.successText)),
        ]),
      ]),
    );
  }
}

class _NewOrder extends StatelessWidget {
  const _NewOrder();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(LucideIcons.inbox, size: 26, color: p.onBrand),
        const Spacer(),
        _label('New order', p.onBrand, size: 11),
        const SizedBox(height: 9),
        _Line(58, color: p.onBrand.withValues(alpha: 0.5)),
        const SizedBox(height: 6),
        _Line(42, color: p.onBrand.withValues(alpha: 0.5)),
      ]),
    );
  }
}

class _Earnings extends StatelessWidget {
  const _Earnings();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Icon(LucideIcons.indian_rupee, size: 24, color: p.onBrand),
        const Spacer(),
        Row(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, height) in [18.0, 28.0, 23.0, 40.0, 52.0].indexed)
            Container(
              width: 9,
              height: height,
              margin: const EdgeInsets.only(left: 5),
              decoration: BoxDecoration(color: p.onBrand.withValues(alpha: i == 4 ? 1 : 0.45), borderRadius: BorderRadius.circular(3)),
            ),
        ]),
      ]),
    );
  }
}

class _Shield extends StatelessWidget {
  const _Shield();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _FrontCard(
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const _Glyph(LucideIcons.shield_check, size: 68),
        const SizedBox(height: 20),
        _Line(72, color: p.accent, height: 7),
        const SizedBox(height: 9),
        const _Line(50),
      ]),
    );
  }
}

class _KeyCard extends StatelessWidget {
  const _KeyCard();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(LucideIcons.key_round, size: 28, color: p.onBrand),
        const Spacer(),
        _Line(56, color: p.onBrand.withValues(alpha: 0.6)),
        const SizedBox(height: 7),
        _Line(40, color: p.onBrand.withValues(alpha: 0.4)),
      ]),
    );
  }
}

class _Code extends StatelessWidget {
  const _Code();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    Widget row() => Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 20,
              height: 24,
              margin: const EdgeInsets.only(left: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: p.onBrand.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(6)),
              child: Container(width: 6, height: 6, decoration: BoxDecoration(color: p.onBrand, shape: BoxShape.circle)),
            ),
        ]);
    return _BackCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Icon(LucideIcons.mail, size: 26, color: p.onBrand),
        const Spacer(),
        row(),
        const SizedBox(height: 6),
        row(),
      ]),
    );
  }
}
