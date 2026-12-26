import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../data/status.dart';
import 'containers.dart';
import 'foundation.dart';
import 'page_header.dart';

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

/// The header of a tab's root screen, described the earlier way (expoPrintbotApp components/ui/BrandHeader.tsx: wordmark
/// and actions, greeting, headline, then a search field or chips). In the voltrack language it is a [PageHeader]: the
/// title, the subtitle (or the greeting), the actions, and the chips that only state something as tags beside the
/// title; the search field and the chips you can tap lead the page on the header's blue band ([PageHeaderParts.lead]). The
/// wordmark (`leading`) is left out: the page title says where you are, the sidebar on tablets shows the logo.
class BrandHeader extends StatelessWidget implements PageHeaderSource {
  const BrandHeader({
    super.key,
    required this.title,
    this.pageTitle,
    this.headlineTone,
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

  /// The page's name ("Shops"): the header's title, and [title] (the headline, "2 shops to review") becomes a tag
  /// beside it in [headlineTone]. Without it [title] is the header's title.
  final String? pageTitle;
  final StatusTone? headlineTone;
  final String? greeting, subtitle;
  final Widget? leading;
  final List<Widget> actions, children;

  /// Kept for the earlier API; nothing overlaps a page header.
  final bool overlap;
  final double? topPadding;
  final double rowGap;

  @override
  PageHeaderParts pageHeader({bool? back, VoidCallback? onBack}) {
    final split = splitHeaderChildren(children);
    final headlineTag = pageTitle != null ? [Pill(label: title, tone: headlineTone ?? StatusTone.accent, dot: false, ring: true)] : const <Widget>[];
    return PageHeaderParts(
      header: PageHeader(title: pageTitle ?? title, subtitle: subtitle ?? greeting, tags: [...headlineTag, ...split.tags], actions: actions, back: back ?? false, onBack: onBack),
      lead: split.lead,
    );
  }

  @override
  Widget build(BuildContext context) => PageHeaderBlock(parts: pageHeader());
}

/// A page header and the blocks that lead the page, stacked (for screens that lay out their own scroll view).
class PageHeaderBlock extends StatelessWidget {
  const PageHeaderBlock({super.key, required this.parts});
  final PageHeaderParts parts;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        parts.header,
        if (parts.lead.isNotEmpty)
          PageHeaderBand(children: parts.lead),
      ]);
}

/// Splits a brand header's children: chips that only state something ("Ready to collect", "₹58", "2 items") become
/// the header's tags; everything else (search fields, chips you can tap, rows of buttons) leads the page, in the
/// gutter.
({List<Widget> tags, List<Widget> lead}) splitHeaderChildren(List<Widget> children) {
  final tags = <Widget>[];
  final lead = <Widget>[];
  Widget inGutter(Widget child) => child is PageIntro ? child : _Gutter(child: child);
  // A chip that only states something, also inside the AnimatedSwitcher that cross-fades it.
  BrandChip? quietChip(Widget child) => switch (child) {
        BrandChip(onPressed: null) => child,
        AnimatedSwitcher(child: final BrandChip inner) when inner.onPressed == null => inner,
        _ => null,
      };
  for (final child in children) {
    if (quietChip(child) case final chip?) {
      tags.add(chip.asTag());
    } else if (child is BrandChipRow) {
      final quiet = [for (final c in child.children) ?quietChip(c)];
      final rest = child.children.where((c) => quietChip(c) == null).toList();
      tags.addAll(quiet.map((c) => c.asTag()));
      if (rest.isNotEmpty) lead.add(inGutter(BrandChipRow(children: rest)));
    } else {
      lead.add(inGutter(child));
    }
  }
  return (tags: tags, lead: lead);
}

class _Gutter extends StatelessWidget {
  const _Gutter({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(padding: context.gutter, child: child);
}

/// A chip under a page header (location "Near Indiranagar", a filter "3 New", "₹187.93 on the way"). One you can tap
/// is a 36 dp outlined pill on the surface (selected: the filled brand pill, white text), or a darker inset with white
/// text on the header's blue (selected: white with blue text), in a 48 dp tap area; one that
/// only states something is a tag ([asTag]) — beside the title when it is in a header's children.
class BrandChip extends StatelessWidget {
  const BrandChip({super.key, required this.label, this.value, this.icon, this.trailingIcon, this.onPressed, this.selected, this.semanticLabel, this.semanticHint, this.tone});
  final String label;

  final Object? value;
  final IconData? icon, trailingIcon;
  final VoidCallback? onPressed;
  final bool? selected;
  final String? semanticLabel;

  /// What tapping does, for screen readers (accessibilityHint): "Shows the orders with this status".
  final String? semanticHint;

  /// The tag's tone when it only states something (neutral when null).
  final StatusTone? tone;

  /// This chip as a header tag: "2 items", "₹58", "Ready to collect".
  Widget asTag() => Pill(label: value != null ? '$value $label' : label, tone: tone ?? StatusTone.neutral, dot: tone != null && tone != StatusTone.neutral, ring: true);

  @override
  Widget build(BuildContext context) {
    if (onPressed == null) return asTag();
    final p = context.pb;
    final isSelected = selected ?? false;
    final onBrand = SurfaceScope.of(context) == SurfaceLevel.brand;
    final fg = onBrand ? (isSelected ? p.brandSurface : p.onBrand) : (isSelected ? p.onAccent : p.text);
    final muted = onBrand ? (isSelected ? p.brandSurface : p.onBrandSecondary) : (isSelected ? p.onAccent : p.textSecondary);
    final fill = onBrand ? (isSelected ? p.onBrand : p.brandOverlay) : (isSelected ? p.accent : p.surface);
    final outline = onBrand ? Colors.transparent : (isSelected ? p.accent : p.borderStrong);
    final spoken = semanticLabel ?? (value != null ? '$value $label' : label);
    Widget chip(bool pressed) => AnimatedContainer(
          duration: Motion.of(context, Motion.press),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: !pressed || isSelected ? fill : (onBrand ? Color.alphaBlend(p.brandOverlay, p.brandOverlay) : p.surfaceSunken),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: outline),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: muted), const SizedBox(width: 6)],
            if (value != null) ...[PbText('$value', variant: TextVariant.subheadStrong, color: fg, tabular: true, weight: FontWeight.w700, maxScale: 1.4), const SizedBox(width: 6)],
            Flexible(child: PbText(label, variant: TextVariant.subheadStrong, color: value != null ? muted : fg, maxLines: 1, maxScale: 1.4)),
            if (trailingIcon != null) ...[const SizedBox(width: 6), Icon(trailingIcon, size: 16, color: muted)],
          ]),
        );
    return Pressable(
      semanticLabel: spoken,
      semanticHint: semanticHint,
      excludeChildSemantics: true,
      selected: selected,
      onPressed: () {
        Haptics.select();
        onPressed!();
      },
      // The pill is drawn 36 dp tall; the tap area around it is 48 dp (Android's minimum, store checks).
      builder: (context, pressed) => Padding(padding: const EdgeInsets.symmetric(vertical: (touchTarget - 36) / 2), child: chip(pressed)),
    );
  }
}

/// The sort or filter button beside a search field: a round icon button as tall as the field, with its outline. Filled
/// when it's [active] (another order than the usual one, filters on). [label] is what a screen reader says.
class ToolbarButton extends StatelessWidget {
  const ToolbarButton({super.key, required this.icon, required this.label, required this.onPressed, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final onBrand = SurfaceScope.of(context) == SurfaceLevel.brand;
    final fill = onBrand ? (active ? p.onBrand : p.brandOverlay) : (active ? p.accent : p.surface);
    final fg = onBrand ? (active ? p.brandSurface : p.onBrand) : (active ? p.onAccent : p.textSecondary);
    return Pressable(
      semanticLabel: label,
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed();
      },
      builder: (context, pressed) => AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        width: Layout.toolbarHeight,
        height: Layout.toolbarHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: !pressed || active ? fill : (onBrand ? Color.alphaBlend(p.brandOverlay, p.brandOverlay) : p.surfaceSunken),
          shape: BoxShape.circle,
          border: Border.all(color: onBrand ? Colors.transparent : (active ? p.accent : p.border)),
        ),
        child: Icon(icon, size: 20, color: fg),
      ),
    );
  }
}

/// A wrapping row of [BrandChip]s. Tappable chips carry their own 6 dp of tap area above and below, which makes the
/// space between rows.
class BrandChipRow extends StatelessWidget {
  const BrandChipRow({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: children);
}

/// A pushed screen's header, described the earlier way (expoPrintbotApp components/ui/BrandHero.tsx: icon tile, a
/// small line, the title and a few facts). In the voltrack language it is a [PageHeader] with the back arrow: the
/// title, the [subtitle] under it (or the small line, [eyebrow], when there is none) and the facts as tags.
class BrandHero extends StatelessWidget implements PageHeaderSource {
  const BrandHero({super.key, required this.title, this.icon, this.leading, this.actions = const [], this.eyebrow, this.subtitle, this.children = const [], this.overlap = true});
  final String title;
  final IconData? icon;
  final Widget? leading;
  final List<Widget> actions, children;
  final String? eyebrow, subtitle;
  final bool overlap;

  @override
  PageHeaderParts pageHeader({bool? back, VoidCallback? onBack}) {
    final split = splitHeaderChildren(children);
    return PageHeaderParts(
      header: PageHeader(title: title, subtitle: subtitle ?? eyebrow, tags: split.tags, actions: actions, back: back, onBack: onBack),
      lead: split.lead,
    );
  }

  @override
  Widget build(BuildContext context) => PageHeaderBlock(parts: pageHeader());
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
