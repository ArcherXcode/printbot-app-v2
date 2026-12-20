import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'containers.dart';
import 'foundation.dart';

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

/// Brand header (expoPrintbotApp components/ui/BrandHeader.tsx): the cobalt block at the top of root screens —
/// wordmark and actions, greeting, headline, and a search pill or chips. Content below overlaps its bottom edge.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, required this.title, this.greeting, this.subtitle, this.leading, this.actions = const [], this.children = const [], this.overlap = true, this.topPadding});
  final String title;
  final String? greeting, subtitle;
  final Widget? leading;
  final List<Widget> actions, children;
  final bool overlap;

  /// Defaults to the status bar height + 4 (the screen draws edge to edge).
  final double? topPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Container(
      color: p.brandSurface,
      padding: EdgeInsets.fromLTRB(20, topPadding ?? MediaQuery.viewPaddingOf(context).top + 4, 20, overlap ? brandOverlap + 20 : 20),
      child: SurfaceScope(
        level: SurfaceLevel.brand,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (leading != null || actions.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(right: 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: leading ?? const SizedBox())), ...actions]),
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (greeting != null) ...[PbText(greeting!, variant: TextVariant.subheadStrong, tone: TextTone.onBrandSecondary, maxLines: 2), const SizedBox(height: 4)],
          Semantics(header: true, child: PbText(title, variant: TextVariant.brandHeadline, tone: TextTone.onBrand)),
          if (subtitle != null) ...[const SizedBox(height: 4), PbText(subtitle!, variant: TextVariant.subhead, tone: TextTone.onBrandSecondary)],
          if (children.isNotEmpty) ...[const SizedBox(height: 14), ...spaced(children, 12)],
        ]),
      ),
    );
  }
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
      builder: (context, pressed) => chip(pressed),
    );
  }
}

/// A wrapping row of BrandChips under a header's title.
class BrandChipRow extends StatelessWidget {
  const BrandChipRow({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: children);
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

SystemUiOverlayStyle canvasStatusBar(BuildContext context) => context.isDark
    ? lightStatusBar
    : const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark, statusBarBrightness: Brightness.light);
