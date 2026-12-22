import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../data/status.dart';
import 'controls.dart';
import 'foundation.dart';
import 'icons.dart';

/// Tile tints: tones (§3.4), service colours (§3.3), or white-on-brand for brand surfaces.
enum TileTone { brand, success, warning, danger, neutral, onBrand, documents, photos, binding, largeFormat, stationery, legal }

({Color bg, Color fg}) tileColors(BuildContext context, TileTone tone) {
  final p = context.pb;
  ({Color bg, Color fg}) svc(ServiceKey key) {
    final c = context.service(key);
    return (bg: c.bg, fg: c.fg);
  }

  return switch (tone) {
    TileTone.brand => (bg: p.accentSubtle, fg: p.accentText),
    TileTone.success => (bg: p.successSubtle, fg: p.successText),
    TileTone.warning => (bg: p.warningSubtle, fg: p.warningText),
    TileTone.danger => (bg: p.dangerSubtle, fg: p.dangerText),
    TileTone.neutral => (bg: p.neutralSubtle, fg: p.neutralText),
    TileTone.onBrand => (bg: p.brandOverlay, fg: p.onBrand),
    TileTone.documents => svc(ServiceKey.documents),
    TileTone.photos => svc(ServiceKey.photos),
    TileTone.binding => svc(ServiceKey.binding),
    TileTone.largeFormat => svc(ServiceKey.largeFormat),
    TileTone.stationery => svc(ServiceKey.stationery),
    TileTone.legal => svc(ServiceKey.legal),
  };
}

/// The icon-tile tint for a status pill's tone (§3.4: accent → brand).
TileTone tileToneOf(StatusTone tone) => switch (tone) {
      StatusTone.accent => TileTone.brand,
      StatusTone.success => TileTone.success,
      StatusTone.warning => TileTone.warning,
      StatusTone.danger => TileTone.danger,
      StatusTone.neutral => TileTone.neutral,
    };

/// A quiet text colour for a status tone (a refund note next to a time).
TextTone textToneOf(StatusTone tone) => switch (tone) {
      StatusTone.accent => TextTone.accentText,
      StatusTone.success => TextTone.textSecondary,
      StatusTone.warning => TextTone.warningText,
      StatusTone.danger => TextTone.dangerText,
      StatusTone.neutral => TextTone.textSecondary,
    };

/// Icon tile (expoPrintbotApp components/ui/IconTile.tsx): a tinted rounded square with a centred icon. 40 pt with a
/// 20 pt icon by default, radius 12 scaled for other sizes. Hidden from screen readers (the row says what it is).
class IconTile extends StatelessWidget {
  const IconTile(IconData this.icon, {super.key, this.tone = TileTone.brand, this.size = 40, this.iconSize, this.round = false, this.background}) : glyph = null;

  /// A drawn icon instead of a font glyph ([building2Glyph]).
  const IconTile.glyph(IconGlyph this.glyph, {super.key, this.tone = TileTone.brand, this.size = 40, this.iconSize, this.round = false, this.background}) : icon = null;
  final IconData? icon;
  final IconGlyph? glyph;
  final TileTone tone;
  final double size;
  final double? iconSize;
  final bool round;

  /// Replaces the tone's tint behind the icon (RN `style={{ backgroundColor }}`), e.g. white on a tinted card.
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final c = tileColors(context, tone);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background ?? c.bg, borderRadius: BorderRadius.circular(round ? size / 2 : (size * 12 / 40).roundToDouble())),
        alignment: Alignment.center,
        child: glyph != null ? glyph!(c.fg, iconSize ?? (size / 2).roundToDouble()) : Icon(icon, size: iconSize ?? (size / 2).roundToDouble(), color: c.fg),
      ),
    );
  }
}

/// v4 card (expoPrintbotApp components/ui/Panel.tsx `Card`): surface, radius 16, soft depth; children see a "surface"
/// background. `flat` = border only (static information); [onPressed] makes it a pressable card.
class PbCard extends StatelessWidget {
  const PbCard({super.key, required this.child, this.padded = true, this.inset = true, this.flat = false, this.onPressed, this.radius = Radii.card, this.semanticLabel});
  final Widget child;
  final bool padded, inset, flat;
  final VoidCallback? onPressed;
  final double radius;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // The outline is painted above the content so a row drawn to the edge can't hide the rounded corners.
    Widget card = Container(
      decoration: flat ? BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(radius)) : Depth.raisedFill(context, radius: radius),
      foregroundDecoration: Depth.outline(flat ? Border.all(color: p.border) : Depth.raisedBorder(context), radius: radius),
      padding: padded ? const EdgeInsets.all(16) : null,
      child: SurfaceScope(level: SurfaceLevel.surface, child: child),
    );
    if (onPressed != null) {
      card = PressableScale(
        semanticLabel: semanticLabel,
        onPressed: () {
          Haptics.select();
          onPressed!();
        },
        child: card,
      );
    }
    return inset ? Padding(padding: gutter, child: card) : card;
  }
}

const _rowPadding = 16.0;
const _iconSize = 20.0;
const _tileSize = 36.0;
const _iconGap = 12.0;
const iconInset = _rowPadding + _iconSize + _iconGap;
const tileInset = _rowPadding + _tileSize + _iconGap;

/// Grouped list section as a v4 card (expoPrintbotApp components/ui/List.tsx `ListSection`): optional title and action,
/// a radius-16 card whose rows are separated by hairlines inset to the text, optional footer. Null children are skipped.
class ListSection extends StatelessWidget {
  const ListSection({super.key, required this.children, this.header, this.headerAction, this.headerActionLabel, this.footer, this.inset = true, this.flat = false});
  final List<Widget?> children;
  final String? header;
  final VoidCallback? headerAction;
  final String? headerActionLabel;
  final Object? footer;
  final bool inset, flat;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final level = SurfaceScope.of(context);
    final rows = children.whereType<Widget>().toList();
    final bordered = level == SurfaceLevel.surface || flat;
    final section = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (header != null || headerAction != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: header != null ? Semantics(header: true, child: PbText(header!, variant: TextVariant.headline)) : const SizedBox()),
            if (headerAction != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptics.select();
                  headerAction!();
                },
                child: Semantics(button: true, child: PbText(headerActionLabel ?? '', variant: TextVariant.subheadStrong, tone: TextTone.link)),
              ),
          ]),
        ),
      if (rows.isNotEmpty)
        Container(
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(Radii.card), boxShadow: bordered ? null : Depth.raisedShadow(context)),
          // Above the rows, so they don't hide the rounded corners.
          foregroundDecoration: Depth.outline(bordered ? Border.all(color: p.border) : Depth.raisedBorder(context)),
          clipBehavior: Clip.antiAlias,
          child: SurfaceScope(
            level: SurfaceLevel.surface,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < rows.length; i++) RowSeparator(show: i < rows.length - 1, child: rows[i]),
            ]),
          ),
        ),
      if (footer != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: footer is String ? PbText(footer as String, variant: TextVariant.footnote, tone: TextTone.textTertiary) : footer as Widget,
        ),
    ]);
    return inset ? Padding(padding: gutter, child: section) : section;
  }
}

/// Tells a row inside a [ListSection] whether to draw its separator (every row but the last). Rows draw their own so it
/// starts at the text; a custom row reads `RowSeparator.of(context)` (RN's injected `separator` prop).
class RowSeparator extends InheritedWidget {
  const RowSeparator({super.key, required this.show, required super.child});
  final bool show;

  /// False outside a ListSection.
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RowSeparator>()?.show ?? false;
  @override
  bool updateShouldNotify(RowSeparator old) => old.show != show;
}

/// One row (expoPrintbotApp components/ui/List.tsx `ListRow`): icon or icon tile · title/subtitle/detail · value ·
/// trailing · checkmark · chevron. At least 52 pt; its own accessibility item.
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.detail,
    this.icon,
    this.iconTone,
    this.leading,
    this.leadingWidth = 40,
    this.value,
    this.monoValue = false,
    this.linkValue = false,
    this.monoTitle = false,
    this.trailing,
    this.chevron,
    this.selected,
    this.destructive = false,
    this.tint = false,
    this.onPressed,
    this.onLongPress,
    this.disabled = false,
    this.separator,
    this.semanticLabel,
    this.semanticHint,
    this.titleLines = 2,
  });

  final String title;
  final String? subtitle, detail, value, semanticLabel, semanticHint;
  final IconData? icon;
  final TileTone? iconTone;
  final Widget? leading, trailing;
  final double leadingWidth;
  final bool monoValue, linkValue, monoTitle, destructive, tint, disabled;
  final bool? chevron, selected, separator;
  final VoidCallback? onPressed, onLongPress;
  final int titleLines;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final showChevron = chevron ?? (onPressed != null && trailing == null && selected == null);
    final tiled = icon != null && iconTone != null;
    final inset = leading != null ? _rowPadding + leadingWidth + _iconGap : (tiled ? tileInset : (icon != null ? iconInset : _rowPadding));
    final titleTone = destructive ? TextTone.dangerText : (tint ? TextTone.link : TextTone.text);
    final leadingView = leading ??
        (tiled
            ? IconTile(icon!, tone: destructive ? TileTone.danger : iconTone!, size: _tileSize, iconSize: 18)
            : icon != null
                ? Icon(icon, size: _iconSize, color: destructive ? p.dangerText : (tint ? p.link : p.textTertiary))
                : null);
    final showSeparator = separator ?? RowSeparator.of(context);
    final badgeTrailing = trailing is Pill || trailing is StatusBadge;
    final cells = <Widget>[
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            PbText(title, variant: monoTitle ? TextVariant.monoStrong : TextVariant.body, tone: titleTone, maxLines: titleLines),
            if (subtitle != null && subtitle!.isNotEmpty) ...[const SizedBox(height: 2), PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary)],
            if (detail != null && detail!.isNotEmpty) ...[const SizedBox(height: 2), PbText(detail!, variant: TextVariant.footnote, tone: TextTone.textTertiary, maxLines: 4)],
          ]),
        ),
      ),
      if (value != null && value!.isNotEmpty) ...[
        const SizedBox(width: 8),
        // Flexible: with large text the value gives way (wraps, then ellipsizes) instead of pushing the row off-screen.
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
            child: PbText(value!, variant: monoValue ? TextVariant.mono : TextVariant.body, tone: linkValue ? TextTone.link : TextTone.textSecondary, tabular: true, maxLines: linkValue || monoValue ? 1 : 2, align: TextAlign.right),
          ),
        ),
      ],
      if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      if (selected == true) ...[const SizedBox(width: 8), Icon(LucideIcons.check, size: 20, color: p.link)],
      if (selected == false) const SizedBox(width: 28),
      if (showChevron) ...[const SizedBox(width: 8), Icon(LucideIcons.chevron_right, size: 18, color: p.textTertiary)],
    ];
    final content = Row(children: [
      const SizedBox(width: _rowPadding),
      if (leadingView != null) ...[leadingView, const SizedBox(width: _iconGap)],
      Expanded(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 13, _rowPadding, 13),
            child: badgeTrailing
                // RN's Badge is `alignSelf: "flex-start"`: a status pill sits at the top, level with the title, while
                // everything else stays centred.
                ? IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final cell in cells) cell is Flexible ? cell : Align(alignment: identical(cell, trailing) ? Alignment.topCenter : Alignment.center, widthFactor: 1, child: cell),
                    ]),
                  )
                : Row(children: cells),
          ),
        ),
      ),
    ]);
    final separatorView = showSeparator ? Container(height: 0.6, margin: EdgeInsets.only(left: inset), color: p.border) : null;
    if (onPressed == null) {
      return Semantics(
        container: true,
        label: semanticLabel,
        excludeSemantics: semanticLabel != null,
        child: ColoredBox(color: p.surface, child: Column(mainAxisSize: MainAxisSize.min, children: [content, ?separatorView])),
      );
    }
    return Pressable(
      semanticLabel: semanticLabel,
      semanticHint: semanticHint,
      selected: selected,
      onLongPress: disabled ? null : onLongPress,
      onPressed: disabled
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      builder: (context, pressed) => Opacity(
        opacity: disabled ? 0.45 : 1,
        child: ColoredBox(color: pressed ? p.surfaceSunken : p.surface, child: Column(mainAxisSize: MainAxisSize.min, children: [content, ?separatorView])),
      ),
    );
  }
}

/// Custom content inside a ListSection (padding and separator handled).
class ListItem extends StatelessWidget {
  const ListItem({super.key, required this.child, this.separator, this.padding = const EdgeInsets.symmetric(horizontal: _rowPadding, vertical: 14), this.color});
  final Widget child;
  final bool? separator;
  final EdgeInsets padding;

  /// Background instead of the surface (RN `style={{ backgroundColor }}`: the sunken total row of a breakdown).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final show = separator ?? RowSeparator.of(context);
    return ColoredBox(
      color: color ?? p.surface,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: Padding(padding: padding, child: Align(alignment: Alignment.centerLeft, child: child))),
        if (show) Container(height: 0.6, margin: const EdgeInsets.only(left: _rowPadding), color: p.border),
      ]),
    );
  }
}

/// Section title above cards in a list ("In progress", "Shops near you").
class ListHeader extends StatelessWidget {
  const ListHeader({super.key, required this.title, this.subtitle, this.trailing, this.topPadding = 24});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final double topPadding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, topPadding, 20, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: PbText(title, variant: TextVariant.headline)),
              if (subtitle != null) PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ]),
      );
}

enum BannerTone { info, success, warning, danger }

/// The one inline notice (expoPrintbotApp components/ui/Banner.tsx): tinted radius-12 panel, icon, title, text and an
/// optional text action. Fades in when it appears.
class PbBanner extends StatelessWidget {
  const PbBanner({super.key, required this.text, this.title, this.tone = BannerTone.info, this.icon, this.actionLabel, this.onAction, this.inset = false});
  final String text;
  final String? title, actionLabel;
  final BannerTone tone;
  final IconData? icon;
  final VoidCallback? onAction;
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (bg, fg, defaultIcon) = switch (tone) {
      BannerTone.info => (p.accentSubtle, p.accentText, LucideIcons.info),
      BannerTone.success => (p.successSubtle, p.successText, LucideIcons.circle_check),
      BannerTone.warning => (p.warningSubtle, p.warningText, LucideIcons.triangle_exclamation_point),
      BannerTone.danger => (p.dangerSubtle, p.dangerText, LucideIcons.circle_exclamation_point),
    };
    final banner = Semantics(
      container: true,
      liveRegion: tone == BannerTone.danger,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.panel)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon ?? defaultIcon, size: 18, color: fg)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null) ...[PbText(title!, variant: TextVariant.subheadStrong, color: fg), const SizedBox(height: 2)],
              PbText(text, variant: TextVariant.subhead),
              if (actionLabel != null && onAction != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptics.select();
                    onAction!();
                  },
                  child: Semantics(
                    button: true,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 28),
                      margin: const EdgeInsets.only(top: 4),
                      alignment: Alignment.centerLeft,
                      child: PbText(actionLabel!, variant: TextVariant.subheadStrong, color: fg),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
    final animated = FadeSlideIn(child: banner);
    return inset ? Padding(padding: gutter, child: animated) : animated;
  }
}

/// v4 empty / error state (expoPrintbotApp components/ui/EmptyState.tsx): 48 pt icon tile, title, one line, at most one
/// action, centred in its own card on the canvas.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, this.message, this.actionLabel, this.onAction, this.icon, this.tone = TileTone.brand, this.card});
  final String title;
  final String? message, actionLabel;
  final VoidCallback? onAction;
  final IconData? icon;
  final TileTone tone;
  final bool? card;

  @override
  Widget build(BuildContext context) {
    final ownCard = card ?? SurfaceScope.of(context) == SurfaceLevel.canvas;
    final body = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: ownCard ? Depth.raised(context) : null,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        IconTile(icon ?? (tone == TileTone.danger ? LucideIcons.circle_exclamation_point : LucideIcons.inbox), tone: tone, size: 48, iconSize: 24),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(children: [
            PbText(title, variant: TextVariant.headline, align: TextAlign.center),
            if (message != null) ...[const SizedBox(height: 4), PbText(message!, variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center)],
          ]),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 16),
          PbButton(label: actionLabel!, variant: tone == TileTone.danger ? ButtonVariant.secondary : ButtonVariant.tinted, onPressed: onAction),
        ],
      ]),
    );
    return ownCard ? Padding(padding: gutter, child: FadeSlideIn(child: body)) : FadeSlideIn(child: body);
  }
}

/// Quiet pulsing placeholder (static with Reduce Motion).
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height = 14, this.radius = 4, this.widthFactor});
  final double? width;
  final double height, radius;
  final double? widthFactor;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = FadeTransition(
      opacity: Tween<double>(begin: 0.6, end: 1).animate(_controller),
      child: Container(height: widget.height, width: widget.width, decoration: BoxDecoration(color: context.pb.skeleton, borderRadius: BorderRadius.circular(widget.radius))),
    );
    return ExcludeSemantics(child: widget.widthFactor != null ? FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: widget.widthFactor, child: box) : box);
  }
}

/// Row-shaped skeletons in a card while a list loads (no spinners for lists).
class SkeletonRows extends StatelessWidget {
  const SkeletonRows({super.key, this.count = 4, this.withLeading = false, this.inset = true});
  final int count;
  final bool withLeading;

  /// Inside the 16 pt gutter (default); false where the parent already pads (a sheet's form, a padded screen).
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      label: 'Loading',
      child: Padding(
        padding: inset ? gutter : EdgeInsets.zero,
        child: Container(
          decoration: Depth.raised(context),
          child: Column(children: [
            for (var i = 0; i < count; i++) ...[
              Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  if (withLeading) ...[const Skeleton(width: 40, height: 40, radius: 12), const SizedBox(width: 12)],
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Skeleton(widthFactor: i.isEven ? 0.55 : 0.42, height: 14, radius: 7),
                      const SizedBox(height: 8),
                      Skeleton(widthFactor: i.isEven ? 0.35 : 0.5, height: 11, radius: 6),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  const Skeleton(width: 48, height: 14, radius: 7),
                ]),
              ),
              if (i < count - 1) Container(height: 0.6, margin: const EdgeInsets.only(left: 16), color: p.border),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Status pill (expoPrintbotApp components/ui/StatusBadge.tsx): full radius, 24 pt, 12 semibold, `{tone}Subtle`
/// background, `{tone}Text` label, optional 6 pt dot. Never a saturated fill.
class Pill extends StatelessWidget {
  const Pill({super.key, required this.label, this.tone = StatusTone.neutral, this.dot = true});
  final String label;
  final StatusTone tone;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (bg, fg, dotColor) = switch (tone) {
      StatusTone.accent => (p.accentSubtle, p.accentText, p.accent),
      StatusTone.success => (p.successSubtle, p.successText, p.success),
      StatusTone.warning => (p.warningSubtle, p.warningText, p.warning),
      StatusTone.danger => (p.dangerSubtle, p.dangerText, p.danger),
      StatusTone.neutral => (p.neutralSubtle, p.neutralText, p.textTertiary),
    };
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot) ...[Container(width: 6, height: 6, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)), const SizedBox(width: 6)],
          Flexible(child: PbText(label, variant: TextVariant.captionStrong, color: fg, maxLines: 1, maxScale: 1.4)),
        ]),
      ),
    );
  }
}

/// Order status pill with the customer or shop/admin wording.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status, this.audience = Audience.customer, this.label});
  final Object? status;
  final Audience audience;
  final String? label;

  @override
  Widget build(BuildContext context) => Pill(label: label ?? orderStatusLabel(status, audience), tone: orderStatusTone(status));
}

/// Up to two initials from a name ("Sharma Xerox & Prints" → "SX").
String initialsOf(String? name) {
  final words = (name ?? '').replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final letters = words.length >= 2 ? '${words[0][0]}${words[1][0]}' : (words.isEmpty ? '' : words[0].substring(0, words[0].length.clamp(0, 2)));
  return letters.isEmpty ? 'P' : letters.toUpperCase();
}

enum AvatarTone { subtle, brand, onBrand }

/// Initials avatar (expoPrintbotApp components/ui/Avatar.tsx).
class Avatar extends StatelessWidget {
  const Avatar({super.key, this.name, this.initials, this.size = 40, this.tone = AvatarTone.subtle});
  final String? name, initials;
  final double size;
  final AvatarTone tone;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (bg, fg) = switch (tone) {
      AvatarTone.brand => (p.accent, p.onAccent),
      AvatarTone.onBrand => (p.onBrand, p.brandSurface),
      AvatarTone.subtle => (p.accentSubtle, p.accentText),
    };
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Text(
          initials ?? initialsOf(name),
          style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: (size * 0.38).roundToDouble(), height: 0.48 / 0.38, color: fg),
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1),
        ),
      ),
    );
  }
}

/// Sticky bottom bar (expoPrintbotApp components/ui/BottomBar.tsx): total on the left, actions on the right, above the
/// safe area; white with 20 pt top corners and a soft upward shadow (a border in dark mode).
class BottomBar extends StatelessWidget {
  const BottomBar({super.key, required this.children, this.value, this.valueLabel = 'Total', this.note, this.hint, this.insetBottom = true});
  final List<Widget> children;
  final String? value, hint;
  final String valueLabel;
  final Object? note;
  final bool insetBottom;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 14, 16, (insetBottom ? (bottom > 12 ? bottom : 12) : 12) + 4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
        border: context.isDark ? Border(top: BorderSide(color: p.border), left: BorderSide(color: p.border), right: BorderSide(color: p.border)) : null,
        boxShadow: context.isDark ? null : const [BoxShadow(color: Color(0x14121826), offset: Offset(0, -4), blurRadius: 13)],
      ),
      child: SurfaceScope(
        level: SurfaceLevel.surface,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (hint != null) ...[
            // Left-aligned like RN's hint line (AnimatedSwitcher would centre it).
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
              child: PbText(hint!, key: ValueKey(hint), variant: TextVariant.footnote, tone: TextTone.textSecondary),
            ),
            const SizedBox(height: 10),
          ],
          Row(children: [
            if (value != null) ...[
              Semantics(
                container: true,
                label: '$valueLabel $value',
                excludeSemantics: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 72),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    PbText(valueLabel, variant: TextVariant.footnote, tone: TextTone.textSecondary),
                    AnimatedSwitcher(duration: Motion.of(context, Motion.press), child: PbText(value!, key: ValueKey(value), variant: TextVariant.title2, tabular: true)),
                  ]),
                ),
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: children.length > 1
                  ? Row(children: [for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: children[i])]])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
            ),
          ]),
          if (note != null) ...[
            const SizedBox(height: 10),
            note is String ? PbText(note as String, variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center) : note as Widget,
          ],
        ]),
      ),
    );
  }
}

/// A row that shows the current settings and expands in place to change them (expoPrintbotApp components/ui/OptionRow.tsx).
class OptionRow extends StatelessWidget {
  const OptionRow({super.key, required this.title, required this.summary, required this.expanded, required this.onToggle, required this.child, this.problem, this.separator});
  final String title, summary;
  final bool expanded;
  final ValueChanged<bool> onToggle;
  final Widget child;
  final String? problem;
  final bool? separator;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final show = separator ?? RowSeparator.of(context);
    return ColoredBox(
      color: p.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Pressable(
          semanticLabel: '$title: $summary',
          semanticHint: expanded ? 'Hides the options' : 'Shows the options to change',
          excludeChildSemantics: true,
          onPressed: () {
            Haptics.select();
            onToggle(!expanded);
          },
          builder: (context, pressed) => Container(
            color: pressed ? p.surfaceSunken : p.surface,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(title, variant: TextVariant.footnote, tone: TextTone.textSecondary),
                  const SizedBox(height: 2),
                  PbText(summary, variant: TextVariant.body, maxLines: expanded ? null : 3),
                  if (problem != null) ...[const SizedBox(height: 2), PbText(problem!, variant: TextVariant.footnote, tone: TextTone.dangerText)],
                ]),
              ),
              const SizedBox(width: 12),
              PbText(expanded ? 'Done' : 'Change', variant: TextVariant.calloutStrong, tone: TextTone.link),
            ]),
          ),
        ),
        AnimatedSize(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          curve: Motion.ease,
          alignment: Alignment.topCenter,
          child: expanded ? Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: child) : const SizedBox(width: double.infinity),
        ),
        if (show) Container(height: 0.6, margin: const EdgeInsets.only(left: 16), color: p.border),
      ]),
    );
  }
}

/// Label + content block inside an expanded OptionRow.
class OptionGroup extends StatelessWidget {
  const OptionGroup({super.key, required this.label, required this.child, this.hint});
  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: PbText(label, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary)),
          if (hint != null) PbText(hint!, variant: TextVariant.footnote, tone: TextTone.textTertiary),
        ]),
        const SizedBox(height: 8),
        child,
      ]);
}

/// Fades and lifts a widget into place once (180 ms; instant with Reduce Motion). Used by banners, empty states,
/// toasts and list entrances.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero, this.offset = 8, this.duration = const Duration(milliseconds: 180)});
  final Widget child;
  final Duration delay, duration;
  final double offset;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: widget.duration);
  late final _curve = CurvedAnimation(parent: _controller, curve: Motion.ease);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _curve,
        child: widget.child,
        builder: (context, child) => Opacity(
          opacity: _curve.value,
          child: Transform.translate(offset: Offset(0, widget.offset * (1 - _curve.value)), child: child),
        ),
      );
}

/// A dashed rounded border (RN `borderStyle: "dashed"`), painted over its child.
class DashedBorder extends StatelessWidget {
  const DashedBorder({super.key, required this.child, required this.color, this.radius = Radii.card, this.width = 1.5, this.dash = 6, this.gap = 4});
  final Widget child;
  final Color color;
  final double radius, width, dash, gap;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _DashedRRectPainter(color: color, radius: radius, strokeWidth: width, dash: dash, gap: gap),
        child: child,
      );
}

class _DashedRRectPainter extends CustomPainter {
  _DashedRRectPainter({required this.color, required this.radius, required this.strokeWidth, required this.dash, required this.gap});
  final Color color;
  final double radius, strokeWidth, dash, gap;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final rrect = RRect.fromRectAndRadius(Rect.fromLTWH(inset, inset, size.width - strokeWidth, size.height - strokeWidth), Radius.circular(math.max(0, radius - inset)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    for (final metric in (Path()..addRRect(rrect)).computeMetrics()) {
      for (double d = 0; d < metric.length; d += dash + gap) {
        canvas.drawPath(metric.extractPath(d, math.min(d + dash, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter old) => old.color != color || old.radius != radius || old.strokeWidth != strokeWidth;
}
