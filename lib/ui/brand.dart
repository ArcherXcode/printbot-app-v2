import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'containers.dart';
import 'foundation.dart';
import 'adaptive.dart';

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// The PrintBot logo (expoPrintbotApp components/ui/Wordmark.tsx `BrandMark`, design/logo/robot.svg): the white robot
/// on a brand-blue rounded tile; on brand surfaces the robot is brand blue on a white tile.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, this.onBrand = false});
  final double size;
  final bool onBrand;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tile = onBrand ? p.onBrand : p.accent;
    final robot = onBrand ? p.brandSurface : p.onBrand;
    final svg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 1000">
<rect width="1000" height="1000" rx="225" fill="${_hex(tile)}"/>
<g fill="${_hex(robot)}">
<path d="M133 167a67 67 0 1 1 134 0a67 67 0 1 1-134 0ZM733 167a67 67 0 1 1 134 0a67 67 0 1 1-134 0ZM175 190h50v240h-50zM775 190h50v240h-50z"/>
<path fill-rule="evenodd" d="M100 660A400 427 0 0 1 900 660A400 240 0 0 1 100 660ZM166 660A334 361 0 0 1 834 660A334 174 0 0 1 166 660Z"/>
<path fill-rule="evenodd" d="M300 478Q315 465 330 470Q500 520 670 470Q685 465 700 478Q750 570 750 665Q750 735 500 735Q250 735 250 665Q250 570 300 478ZM333 625a42 42 0 1 0 84 0a42 42 0 1 0-84 0ZM583 625a42 42 0 1 0 84 0a42 42 0 1 0-84 0Z"/>
</g></svg>''';
    return ExcludeSemantics(child: SvgPicture.string(svg, width: size, height: size));
  }
}

/// The robot alone (no tile) in one colour: the launch screen's mark (android splash_robot.png is the same drawing).
/// Painted directly, not from SVG, so it is there on the very first frame: the splash takes over from Android's launch
/// screen without the robot blinking out while an SVG would decode.
class RobotMark extends StatelessWidget {
  const RobotMark({super.key, this.size = 106, this.color = const Color(0xFFFFFFFF), this.eyesOpen = 1});
  /// Width of the robot itself (antenna tip to antenna tip).
  final double size;
  final Color color;

  /// 1 open, towards 0 closed (a blink).
  final double eyesOpen;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(size: Size.square(size), painter: _RobotPainter(color, eyesOpen)));
}

/// BrandMark's robot paths (its 1000-unit tile; the robot spans 100…900), as Flutter paths.
class _RobotPainter extends CustomPainter {
  const _RobotPainter(this.color, this.eyesOpen);
  final Color color;
  final double eyesOpen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 800)
      ..translate(-100, -100);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    // Antennas: balls and sticks.
    final antennas = Path()
      ..addOval(Rect.fromCircle(center: const Offset(200, 167), radius: 67))
      ..addOval(Rect.fromCircle(center: const Offset(800, 167), radius: 67))
      ..addRect(const Rect.fromLTWH(175, 190, 50, 240))
      ..addRect(const Rect.fromLTWH(775, 190, 50, 240));
    // Head outline: a ring of two half-ellipses each, outer and inner.
    final head = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(100, 660)
      ..arcToPoint(const Offset(900, 660), radius: const Radius.elliptical(400, 427))
      ..arcToPoint(const Offset(100, 660), radius: const Radius.elliptical(400, 240))
      ..close()
      ..moveTo(166, 660)
      ..arcToPoint(const Offset(834, 660), radius: const Radius.elliptical(334, 361))
      ..arcToPoint(const Offset(166, 660), radius: const Radius.elliptical(334, 174))
      ..close();
    // Visor with the two eyes cut out.
    final face = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(300, 478)
      ..quadraticBezierTo(315, 465, 330, 470)
      ..quadraticBezierTo(500, 520, 670, 470)
      ..quadraticBezierTo(685, 465, 700, 478)
      ..quadraticBezierTo(750, 570, 750, 665)
      ..quadraticBezierTo(750, 735, 500, 735)
      ..quadraticBezierTo(250, 735, 250, 665)
      ..quadraticBezierTo(250, 570, 300, 478)
      ..close()
      ..addOval(Rect.fromCenter(center: const Offset(375, 625), width: 84, height: 84 * eyesOpen.clamp(0.08, 1)))
      ..addOval(Rect.fromCenter(center: const Offset(625, 625), width: 84, height: 84 * eyesOpen.clamp(0.08, 1)));
    canvas
      ..drawPath(antennas, paint)
      ..drawPath(head, paint)
      ..drawPath(face, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_RobotPainter oldDelegate) => oldDelegate.color != color || oldDelegate.eyesOpen != eyesOpen;
}

/// "PrintBot" wordmark with the logo tile (Inter 700, −0.02 em).
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.large = false, this.onBrand = false});
  final bool large, onBrand;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        label: 'PrintBot',
        excludeSemantics: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          BrandMark(size: large ? 34 : 28, onBrand: onBrand),
          const SizedBox(width: 10),
          PbText('PrintBot', variant: large ? TextVariant.title3 : TextVariant.headline, tone: onBrand ? TextTone.onBrand : TextTone.text, weight: FontWeight.w700),
        ]),
      );
}

/// How far the first card below a brand header overlaps its bottom edge (§4: 24–32).
const brandOverlap = 28.0;

/// Set by PbScreen: false when nothing is pulled up over the brand header (`brandOverlap: false`), so the header
/// drops the room it keeps for an overlapping card.
class BrandOverlap extends InheritedWidget {
  const BrandOverlap({super.key, required this.overlapped, required super.child});
  final bool overlapped;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BrandOverlap>()?.overlapped ?? true;

  @override
  bool updateShouldNotify(BrandOverlap oldWidget) => oldWidget.overlapped != overlapped;
}

/// Brand header (expoPrintbotApp components/ui/BrandHeader.tsx): the cobalt block at the top of root screens —
/// wordmark and actions, greeting, headline, and a search pill or chips. Content below overlaps its bottom edge. In
/// dark mode the band is a neutral grey a step above the canvas that fades into it over its last [_darkFade] dp, so
/// it has no hard bottom edge behind the first card.
class BrandHeader extends StatelessWidget {
  const BrandHeader({
    super.key,
    required this.title,
    this.greeting,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.children = const [],
    this.overlap = true,
    this.topPadding,
    this.rowGap = 6,
  });
  final String title;
  final String? greeting, subtitle;
  final Widget? leading;
  final List<Widget> actions, children;
  final bool overlap;

  /// Defaults to the status bar height + 12 (the screen draws edge to edge), so the wordmark row has room under the
  /// status bar.
  final double? topPadding;

  /// Between the wordmark/actions row and the greeting. The row's 48 dp tap targets already hold 4–10 dp of air, so
  /// 6 makes the wordmark, the greeting and the headline read as one group.
  final double rowGap;

  static const _darkFade = 88.0;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final overlapped = overlap && BrandOverlap.of(context);
    final body = Padding(
      padding: EdgeInsets.fromLTRB(20, topPadding ?? MediaQuery.viewPaddingOf(context).top + 12, 20, overlapped ? brandOverlap + 20 : 20),
      // The band runs edge to edge; its content lines up with the screen's 720 dp column on tablets and foldables.
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: SurfaceScope(
          level: SurfaceLevel.brand,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: contentMaxWidth - 2 * context.spacing.gutter),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (leading != null || actions.isNotEmpty) ...[
                // As tall as the 48 dp action buttons whether or not a tab has one, so the wordmark doesn't move
                // between tabs (Orders has the bell, Earnings has none).
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: leading ?? const SizedBox())), ...actions]),
                ),
                SizedBox(height: rowGap),
              ],
              if (greeting != null) ...[PbText(greeting!, variant: TextVariant.subheadStrong, tone: TextTone.onBrandSecondary, maxLines: 2), const SizedBox(height: 4)],
              Semantics(header: true, child: PbText(title, variant: TextVariant.brandHeadline, tone: TextTone.onBrand)),
              if (subtitle != null) ...[const SizedBox(height: 4), PbText(subtitle!, variant: TextVariant.subhead, tone: TextTone.onBrandSecondary)],
              if (children.isNotEmpty) ...[const SizedBox(height: 16), ...spaced(children, context.spacing.stackGap)],
            ]),
          ),
        ),
      ),
    );
    if (!context.isDark) return ColoredBox(color: p.brandSurface, child: body);
    return CustomPaint(painter: _FadingBandPainter(band: p.brandSurface, canvas: p.canvas, fade: overlapped ? _darkFade : _darkFade / 2), child: body);
  }
}

/// The dark header band: [band], then a fade to [canvas] over the last [fade] dp.
class _FadingBandPainter extends CustomPainter {
  const _FadingBandPainter({required this.band, required this.canvas, required this.fade});
  final Color band, canvas;
  final double fade;

  @override
  void paint(Canvas c, Size size) {
    final start = (size.height - fade).clamp(0.0, size.height);
    c.drawRect(Rect.fromLTWH(0, 0, size.width, start), Paint()..color = band);
    final rect = Rect.fromLTWH(0, start, size.width, size.height - start);
    c.drawRect(rect, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [band, canvas]).createShader(rect));
  }

  @override
  bool shouldRepaint(_FadingBandPainter old) => old.band != band || old.canvas != canvas || old.fade != fade;
}

/// Pill on a brand surface (location chip, stat chip "3 New", filter): white text on `brandOverlay`; selected chips are
/// white with brand text.
class BrandChip extends StatelessWidget {
  const BrandChip({super.key, required this.label, this.value, this.icon, this.trailingIcon, this.onPressed, this.selected, this.semanticLabel, this.semanticHint});
  final String label;
  final Object? value;
  final IconData? icon, trailingIcon;
  final VoidCallback? onPressed;
  final bool? selected;
  final String? semanticLabel;

  /// What tapping does, for screen readers (accessibilityHint): "Shows the orders with this status".
  final String? semanticHint;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final isSelected = selected ?? false;
    final fg = isSelected ? p.brandSurface : p.onBrand;
    final spoken = semanticLabel ?? (value != null ? '$value $label' : label);
    Widget chip(bool pressed) => AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: pressed ? 0.75 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: isSelected ? p.onBrand : p.brandOverlay, borderRadius: BorderRadius.circular(999)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
              if (value != null) ...[PbText('$value', variant: TextVariant.subheadStrong, color: fg, tabular: true, weight: FontWeight.w700, maxScale: 1.4), const SizedBox(width: 6)],
              Flexible(
                child: PbText(label, variant: TextVariant.subheadStrong, color: isSelected ? p.brandSurface : (value != null ? p.onBrandSecondary : p.onBrand), maxLines: 1, maxScale: 1.4),
              ),
              if (trailingIcon != null) ...[const SizedBox(width: 6), Icon(trailingIcon, size: 15, color: fg)],
            ]),
          ),
        );
    if (onPressed == null) return Semantics(container: true, label: spoken, excludeSemantics: true, child: chip(false));
    return Pressable(
      semanticLabel: spoken,
      semanticHint: semanticHint,
      excludeChildSemantics: true,
      selected: selected,
      onPressed: () {
        Haptics.select();
        onPressed!();
      },
      // The pill stays 34 pt; the tap area around it is 48 dp tall (Android's minimum, store checks).
      builder: (context, pressed) => Padding(padding: const EdgeInsets.symmetric(vertical: (touchTarget - 34) / 2), child: chip(pressed)),
    );
  }
}

/// A wrapping row of BrandChips under a header's title. Tappable chips carry their own 7 dp of tap area above and
/// below, which makes the space between rows; the negative margin keeps the row where the pills used to start.
class BrandChipRow extends StatelessWidget {
  const BrandChipRow({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: children);
}

/// Hero for pushed screens (expoPrintbotApp components/ui/BrandHero.tsx): the screen's icon in a white-on-cobalt tile,
/// a small line, the title and a few facts, running on from the cobalt nav bar (`PbScreen.brandNavBar`).
class BrandHero extends StatelessWidget {
  const BrandHero({super.key, required this.title, this.icon, this.leading, this.actions = const [], this.eyebrow, this.subtitle, this.children = const [], this.overlap = true});
  final String title;
  final IconData? icon;
  final Widget? leading;
  final List<Widget> actions, children;
  final String? eyebrow, subtitle;
  final bool overlap;

  @override
  Widget build(BuildContext context) => BrandHeader(
        topPadding: 4,
        rowGap: 14,
        overlap: overlap,
        leading: leading ?? (icon != null ? IconTile(icon!, tone: TileTone.onBrand, size: 52, iconSize: 26) : null),
        actions: actions,
        greeting: eyebrow,
        title: title,
        subtitle: subtitle,
        children: children,
      );
}

/// Light status-bar icons (screens with a brand header or a cobalt nav bar).
const lightStatusBar = SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.light, statusBarBrightness: Brightness.dark);

/// The app draws behind Android's navigation bar (edge to edge, main.dart): keep that bar transparent without the
/// contrast scrim, and its buttons and gesture handle light over a dark or brand bottom, dark over a light one.
SystemUiOverlayStyle withNavigationBar(SystemUiOverlayStyle style, {required bool darkBottom}) => style.copyWith(
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarIconBrightness: darkBottom ? Brightness.light : Brightness.dark,
    );

/// A brand (cobalt) header: light status-bar icons. The bottom follows the theme unless the whole screen is brand or
/// dark (`darkBottom`).
SystemUiOverlayStyle brandStatusBar(BuildContext context, {bool darkBottom = false}) =>
    withNavigationBar(lightStatusBar, darkBottom: darkBottom || context.isDark);

SystemUiOverlayStyle canvasStatusBar(BuildContext context) => withNavigationBar(
      context.isDark
          ? lightStatusBar
          : const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark, statusBarBrightness: Brightness.light),
      darkBottom: context.isDark,
    );
