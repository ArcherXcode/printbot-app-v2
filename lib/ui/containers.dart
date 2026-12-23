import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../data/status.dart';
import 'adaptive.dart' show contentMaxWidth;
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
/// 20 pt icon by default, the design's tile radius (12) scaled for other sizes. Hidden from screen readers (the row
/// says what it is).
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
        decoration: BoxDecoration(color: background ?? c.bg, borderRadius: BorderRadius.circular(round ? size / 2 : (size * context.radii.tile / 40).roundToDouble())),
        alignment: Alignment.center,
        child: glyph != null ? glyph!(c.fg, iconSize ?? (size / 2).roundToDouble()) : Icon(icon, size: iconSize ?? (size / 2).roundToDouble(), color: c.fg),
      ),
    );
  }
}

/// v4 card (expoPrintbotApp components/ui/Panel.tsx `Card`): surface, radius 16, soft depth; children see a "surface"
/// background. `flat` = border only (static information); [onPressed] makes it a pressable card. The radius, padding
/// and style come from the design (`radii.card`, `components.card`).
class PbCard extends StatelessWidget {
  const PbCard({super.key, required this.child, this.padded = true, this.inset = true, this.flat = false, this.onPressed, this.radius, this.semanticLabel});
  final Widget child;
  final bool padded, inset, flat;
  final VoidCallback? onPressed;

  /// Defaults to the design's card radius.
  final double? radius;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final radius = this.radius ?? context.radii.card;
    // The outline is painted above the content so a row drawn to the edge can't hide the rounded corners.
    Widget card = Container(
      decoration: flat ? BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(radius)) : Depth.raisedFill(context, radius: radius),
      foregroundDecoration: Depth.outline(context, flat ? Border.all(color: p.border) : Depth.raisedBorder(context), radius: radius),
      padding: padded ? EdgeInsets.all(context.design.card.padding) : null,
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
    return inset ? Padding(padding: context.gutter, child: card) : card;
  }
}

const _iconSize = 20.0;
const _tileSize = 36.0;
const _iconGap = 12.0;

/// 13 dp above and below a row's text (a one-line row is then exactly 48 dp). Row heights (56 dp with a leading tile,
/// avatar or picture, 48 dp otherwise) and
/// the side padding (16 dp) are design tokens (`components.list_row`); a row you can tap is never below 48 dp.
const _rowTextPadding = 13.0;

final _hasLetters = RegExp(r'\p{L}', unicode: true);

/// A section card (the voltrack `Panel`, reactPrintbotDashboard docs/design-system.md §0.4): a radius-12 card whose
/// rows are separated by hairlines inset to the text. With a [header] the card opens with a header row — at least
/// 48 dp, 10 × 16 dp, an optional 16 dp muted [headerIcon], the title (15/20 600), an optional [headerSubtitle] (12/16
/// `textSecondary`) and the action link at the right — and a divider under it. A text [footer] is the card's last row
/// (13 dp `textTertiary` over a top border); a widget footer sits under the card. Null children are skipped.
class ListSection extends StatelessWidget {
  const ListSection({
    super.key,
    required this.children,
    this.header,
    this.headerIcon,
    this.headerSubtitle,
    this.headerTrailing,
    this.headerAction,
    this.headerActionLabel,
    this.footer,
    this.inset = true,
    this.flat = false,
  });
  final List<Widget?> children;
  final String? header, headerSubtitle;
  final IconData? headerIcon;

  /// At the header's right instead of the action link (a count, a total).
  final Widget? headerTrailing;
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
    final hasHeader = header != null || headerAction != null;
    final textFooter = footer is String ? footer as String : null;
    final section = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Container(
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(context.radii.card), boxShadow: bordered ? null : Depth.raisedShadow(context)),
        // Above the rows, so they don't hide the rounded corners.
        foregroundDecoration: Depth.outline(context, bordered ? Border.all(color: p.border) : Depth.raisedBorder(context)),
        clipBehavior: Clip.antiAlias,
        child: SurfaceScope(
          level: SurfaceLevel.surface,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (hasHeader)
              PanelHeader(
                title: header ?? '',
                subtitle: headerSubtitle,
                icon: headerIcon,
                trailing: headerTrailing ??
                    (headerAction != null ? PanelHeaderAction(label: headerActionLabel ?? '', onPressed: headerAction!) : null),
                divider: rows.isNotEmpty || textFooter != null,
              ),
            for (var i = 0; i < rows.length; i++) RowSeparator(show: i < rows.length - 1, child: rows[i]),
            if (textFooter != null)
              Container(
                decoration: BoxDecoration(border: rows.isNotEmpty || hasHeader ? Border(top: BorderSide(color: p.border)) : null),
                padding: EdgeInsets.symmetric(horizontal: context.design.listRow.paddingX, vertical: 12),
                child: PbText(textFooter, variant: TextVariant.footnote, tone: TextTone.textTertiary),
              ),
          ]),
        ),
      ),
      if (footer is Widget) Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 0), child: footer as Widget),
    ]);
    return inset ? Padding(padding: context.gutter, child: section) : section;
  }
}

/// A section card's header row (§0.4): at least 48 dp, 10 × 16 dp, an optional 16 dp muted icon, the title (15/20 600)
/// and an optional subtitle 2 dp under it (12/16 `textSecondary`), [trailing] at the right; a divider under it.
class PanelHeader extends StatelessWidget {
  const PanelHeader({super.key, required this.title, this.subtitle, this.icon, this.trailing, this.divider = true});
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final padX = context.design.listRow.paddingX;
    return Container(
      constraints: const BoxConstraints(minHeight: Layout.panelHeaderHeight),
      padding: EdgeInsets.fromLTRB(padX, 10, trailing != null ? padX - 4 : padX, 10),
      decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: p.border)) : null),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: Layout.panelIcon, color: p.textTertiary), const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (title.isNotEmpty) Semantics(header: true, child: PbText(title, variant: TextVariant.calloutStrong)),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 2),
              PbText(subtitle!, variant: TextVariant.caption, tone: TextTone.textSecondary, weight: FontWeight.w400),
            ],
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      ]),
    );
  }
}

/// The text link at the right of a section card's header ("All orders", "Edit"): 14 dp 600 in `link`, in a 48 dp tap
/// area.
class PanelHeaderAction extends StatelessWidget {
  const PanelHeaderAction({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Haptics.select();
            onPressed();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: touchTarget, minWidth: touchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Align(widthFactor: 1, child: PbText(label, variant: TextVariant.subheadStrong, tone: TextTone.link)),
            ),
          ),
        ),
      );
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
/// trailing · checkmark · chevron. 52 dp (56 with a leading tile), its own accessibility item.
///
/// Alignment rules, so a list reads as one column whatever its rows hold:
/// * every row's last element (chevron, switch, value, badge) ends at the same right edge, 16 dp in; the chevron and
///   the switch are drawn flush with it ([RowChevron], [PbSwitch]);
/// * the title wins over the value: the value takes what the title leaves, down to 30 % of the width, then it is cut
///   short with an ellipsis before the title has to wrap ([RowLabels]);
/// * the leading icon is centred on a one-line row and on the first line of a taller one;
/// * the separator starts where the text does.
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
    final tokens = context.design.listRow;
    final rowPadding = tokens.paddingX;
    final showChevron = chevron ?? (onPressed != null && trailing == null && selected == null);
    final tiled = icon != null && iconTone != null;
    final inset = rowPadding + (leading != null ? leadingWidth + _iconGap : (tiled ? _tileSize + _iconGap : (icon != null ? _iconSize + _iconGap : 0)));
    final titleTone = destructive ? TextTone.dangerText : (tint ? TextTone.link : TextTone.text);
    final leadingView = leading ??
        (tiled
            ? IconTile(icon!, tone: destructive ? TileTone.danger : iconTone!, size: _tileSize, iconSize: 18)
            : icon != null
                ? Icon(icon, size: _iconSize, color: destructive ? p.dangerText : (tint ? p.link : p.textTertiary))
                : null);
    final showSeparator = separator ?? RowSeparator.of(context);
    final badgeTrailing = trailing is Pill || trailing is StatusBadge;
    final designHeight = leading != null || tiled ? tokens.leadingMinHeight : tokens.minHeight;
    final minHeight = onPressed != null || onLongPress != null ? math.max(designHeight, touchTarget) : designHeight;
    final titleVariant = monoTitle ? TextVariant.monoStrong : TextVariant.body;
    // The first line's height at the reader's text size (PbText caps body text at 1.8×): the leading icon is centred
    // on a band this tall plus the padding, which is the whole row when the text fits on one line.
    final titleStyle = context.design.typeScale[titleVariant]!;
    final lineHeight = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8).scale(titleStyle.fontSize!) * titleStyle.height!;
    final firstLineBand = math.max(minHeight, lineHeight + 2 * _rowTextPadding);

    // Only the title claims width against the value: the subtitle and detail wrap in whatever is left.
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      PbText(title, variant: titleVariant, tone: titleTone, maxLines: titleLines),
      if (subtitle != null && subtitle!.isNotEmpty) ...[const SizedBox(height: 2), _WrapsToFit(child: PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary))],
      if (detail != null && detail!.isNotEmpty) ...[const SizedBox(height: 2), _WrapsToFit(child: PbText(detail!, variant: TextVariant.footnote, tone: TextTone.textTertiary, maxLines: 4))],
    ]);
    final labels = Padding(
      padding: const EdgeInsets.symmetric(vertical: _rowTextPadding),
      child: value != null && value!.isNotEmpty
          ? RowLabels(
              label: text,
              // Tabular figures line numbers up, but Inter also widens the hyphen with them ("demo - shop" in an email), so
              // a value with letters keeps its own spacing.
              value: PbText(value!, variant: monoValue ? TextVariant.mono : TextVariant.body, tone: linkValue ? TextTone.link : TextTone.textSecondary, tabular: !_hasLetters.hasMatch(value!), maxLines: linkValue || monoValue ? 1 : 2, align: TextAlign.right),
            )
          : Align(alignment: AlignmentDirectional.centerStart, widthFactor: 1, child: text),
    );
    final ends = <Widget>[
      if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      if (selected == true) ...[const SizedBox(width: 8), Icon(LucideIcons.check, size: 20, color: p.link)],
      if (selected == false) const SizedBox(width: 28),
      if (showChevron) ...[const SizedBox(width: 8), const RowChevron()],
    ];
    final pillOnly = badgeTrailing && (value == null || value!.isEmpty) && selected == null && !showChevron;
    final Widget main = pillOnly
        // RN's Badge is `alignSelf: "flex-start"`: a status pill sits at the top, level with the title. It shares only
        // the title's line, so the subtitle and detail under it run the full width instead of wrapping beside an empty
        // column (a payout's "41 orders · ₹5,167 sales − ₹360.20 fees" on one line).
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: _rowTextPadding),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: PbText(title, variant: titleVariant, tone: titleTone, maxLines: titleLines)),
                  const SizedBox(width: 12),
                  trailing!,
                ]),
                if (subtitle != null && subtitle!.isNotEmpty) ...[const SizedBox(height: 2), PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary)],
                if (detail != null && detail!.isNotEmpty) ...[const SizedBox(height: 2), PbText(detail!, variant: TextVariant.footnote, tone: TextTone.textTertiary, maxLines: 4)],
              ]),
            ),
          )
        : badgeTrailing
        // A pill next to a value or a chevron: the pill at the top, level with the title, everything else centred.
        ? IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: labels)),
              for (final end in ends)
                Align(
                  alignment: identical(end, trailing) ? Alignment.topCenter : Alignment.center,
                  widthFactor: 1,
                  child: identical(end, trailing) ? Padding(padding: const EdgeInsets.only(top: _rowTextPadding), child: end) : end,
                ),
            ]),
          )
        : Row(children: [Expanded(child: labels), ...ends]);
    final content = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: rowPadding),
      if (leadingView != null) ...[
        SizedBox(height: firstLineBand, child: Center(child: leadingView)),
        const SizedBox(width: _iconGap),
      ],
      Expanded(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(padding: EdgeInsetsDirectional.only(end: rowPadding), child: main),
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

/// The row chevron (Lucide chevron-right, 18 dp), in a box only as wide as its stroke: its right edge is where the
/// values and switches of the neighbouring rows end.
class RowChevron extends StatelessWidget {
  const RowChevron({super.key, this.color});
  final Color? color;

  /// The glyph's stroke spans 6…12 of the 18 dp icon.
  static const width = 6.0;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: 18,
        child: OverflowBox(maxWidth: 18, child: Icon(LucideIcons.chevron_right, size: 18, color: color ?? context.pb.textTertiary)),
      );
}

/// Text that takes the width it is given and wraps there: it claims none in a width negotiation (its intrinsic widths
/// are 0), so a row's value is measured against the title alone.
class _WrapsToFit extends SingleChildRenderObjectWidget {
  const _WrapsToFit({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWrapsToFit();
}

class _RenderWrapsToFit extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}

/// A row's text and its value side by side, the text first: the value keeps its natural width while both fit; when
/// they don't, it gives way down to [minValueFraction] of the width (ellipsized there) before the text has to wrap.
/// Both are centred on each other ([top]: level at the top, for a value read against the first line); the value is
/// right-aligned.
class RowLabels extends MultiChildRenderObjectWidget {
  RowLabels({super.key, required Widget label, required Widget value, this.gap = 12, this.minValueFraction = 0.3, this.top = false}) : super(children: [label, value]);
  final double gap, minValueFraction;
  final bool top;

  @override
  RenderRowLabels createRenderObject(BuildContext context) => RenderRowLabels(gap, minValueFraction, Directionality.of(context), top);

  @override
  void updateRenderObject(BuildContext context, RenderRowLabels renderObject) => renderObject
    ..gap = gap
    ..minValueFraction = minValueFraction
    ..textDirection = Directionality.of(context)
    ..top = top;
}

class _RowLabelsParentData extends ContainerBoxParentData<RenderBox> {}

class RenderRowLabels extends RenderBox with ContainerRenderObjectMixin<RenderBox, _RowLabelsParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _RowLabelsParentData> {
  RenderRowLabels(this._gap, this._minValueFraction, this._textDirection, this._top);

  double _gap, _minValueFraction;
  TextDirection _textDirection;
  bool _top;

  bool get top => _top;
  set top(bool v) {
    if (v == _top) return;
    _top = v;
    markNeedsLayout();
  }

  double get gap => _gap;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  double get minValueFraction => _minValueFraction;
  set minValueFraction(double v) {
    if (v == _minValueFraction) return;
    _minValueFraction = v;
    markNeedsLayout();
  }

  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsLayout();
  }

  RenderBox get _label => firstChild!;
  RenderBox get _value => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RowLabelsParentData) child.parentData = _RowLabelsParentData();
  }

  /// The label's and the value's widths for [width].
  (double, double) split(double width) {
    final label = _label.getMaxIntrinsicWidth(double.infinity);
    final value = _value.getMaxIntrinsicWidth(double.infinity);
    double valueWidth;
    if (label + gap + value <= width) {
      valueWidth = value;
    } else {
      valueWidth = math.min(value, math.max(width * minValueFraction, width - gap - label));
    }
    valueWidth = valueWidth.clamp(0.0, math.max(0.0, width - gap));
    return (math.max(0.0, width - gap - valueWidth), valueWidth);
  }

  @override
  double computeMinIntrinsicWidth(double height) => _label.getMinIntrinsicWidth(height) + gap + _value.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) => _label.getMaxIntrinsicWidth(height) + gap + _value.getMaxIntrinsicWidth(height);

  double _height(double width, double Function(RenderBox child, double width) measure) {
    if (!width.isFinite) return math.max(measure(_label, double.infinity), measure(_value, double.infinity));
    final (labelWidth, valueWidth) = split(width);
    return math.max(measure(_label, labelWidth), measure(_value, valueWidth));
  }

  @override
  double computeMinIntrinsicHeight(double width) => _height(width, (child, w) => child.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) => _height(width, (child, w) => child.getMaxIntrinsicHeight(w));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final (labelWidth, valueWidth) = split(constraints.maxWidth);
    final label = _label.getDryLayout(BoxConstraints(maxWidth: labelWidth));
    final value = _value.getDryLayout(BoxConstraints(maxWidth: valueWidth));
    return constraints.constrain(Size(constraints.maxWidth, math.max(label.height, value.height)));
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final (labelWidth, valueWidth) = split(width);
    _label.layout(BoxConstraints(maxWidth: labelWidth), parentUsesSize: true);
    _value.layout(BoxConstraints(maxWidth: valueWidth), parentUsesSize: true);
    size = constraints.constrain(Size(width, math.max(_label.size.height, _value.size.height)));
    final rtl = textDirection == TextDirection.rtl;
    double dy(RenderBox child) => top ? 0 : (size.height - child.size.height) / 2;
    (_label.parentData! as _RowLabelsParentData).offset = Offset(rtl ? size.width - _label.size.width : 0, dy(_label));
    (_value.parentData! as _RowLabelsParentData).offset = Offset(rtl ? 0 : size.width - _value.size.width, dy(_value));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}

/// Custom content inside a ListSection (padding and separator handled).
class ListItem extends StatelessWidget {
  const ListItem({super.key, required this.child, this.separator, this.padding, this.color});
  final Widget child;
  final bool? separator;

  /// Defaults to the rows' side padding (`components.list_row.padding_x`) and 14 dp above and below.
  final EdgeInsets? padding;

  /// Background instead of the surface (RN `style={{ backgroundColor }}`: the sunken total row of a breakdown).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final show = separator ?? RowSeparator.of(context);
    final row = context.design.listRow;
    return ColoredBox(
      color: color ?? p.surface,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: row.minHeight),
          child: Padding(padding: padding ?? EdgeInsets.symmetric(horizontal: row.paddingX, vertical: 14), child: Align(alignment: Alignment.centerLeft, child: child)),
        ),
        if (show) Container(height: 0.6, margin: EdgeInsets.only(left: row.paddingX), color: p.border),
      ]),
    );
  }
}

/// Section title above a group of cards (the voltrack `SectionTitle`): 15/20 600 and a 12 dp description, 8 dp above
/// the group, in line with the cards' edge ("In progress", "Shops near you").
class ListHeader extends StatelessWidget {
  const ListHeader({super.key, required this.title, this.subtitle, this.trailing, this.topPadding = 16});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final double topPadding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(context.spacing.gutter + 4, topPadding, context.spacing.gutter + 4, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: PbText(title, variant: TextVariant.calloutStrong)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                PbText(subtitle!, variant: TextVariant.caption, tone: TextTone.textSecondary, weight: FontWeight.w400),
              ],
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
    final (bg, fg, solid, defaultIcon) = switch (tone) {
      BannerTone.info => (p.accentSubtle, p.accentText, p.accent, LucideIcons.info),
      BannerTone.success => (p.successSubtle, p.successText, p.success, LucideIcons.circle_check),
      BannerTone.warning => (p.warningSubtle, p.warningText, p.warning, LucideIcons.triangle_exclamation_point),
      BannerTone.danger => (p.dangerSubtle, p.dangerText, p.danger, LucideIcons.circle_exclamation_point),
    };
    // The voltrack notice: the tone's subtle fill with a hairline in the tone, 12 × 16 dp.
    final banner = Semantics(
      container: true,
      liveRegion: tone == BannerTone.danger,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(context.radii.panel),
          border: Border.all(color: Color.alphaBlend(solid.withValues(alpha: 0.3), bg)),
        ),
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
    return inset ? Padding(padding: context.gutter, child: animated) : animated;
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
    return ownCard ? Padding(padding: context.gutter, child: FadeSlideIn(child: body)) : FadeSlideIn(child: body);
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

  /// Inside the gutter (default); false where the parent already pads (a sheet's form, a padded screen).
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      label: 'Loading',
      child: Padding(
        padding: inset ? context.gutter : EdgeInsets.zero,
        child: Container(
          decoration: Depth.raised(context),
          child: Column(children: [
            for (var i = 0; i < count; i++) ...[
              Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  if (withLeading) ...[Skeleton(width: 40, height: 40, radius: context.radii.tile), const SizedBox(width: 12)],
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

/// Tag (the voltrack tag, reactPrintbotDashboard docs/design-system.md §0.6): 20 dp tall, fully rounded, 0 8 dp, 12/16
/// 500, `{tone}Subtle` fill and `{tone}Text` label (neutral adds a `border` hairline), an optional 6 dp dot in the
/// tone's solid colour. [ring] adds a hairline in the tone (tags in a page header). Never a saturated fill, and always
/// a word, never colour alone.
class Pill extends StatelessWidget {
  const Pill({super.key, required this.label, this.tone = StatusTone.neutral, this.dot = true, this.ring = false});
  final String label;
  final StatusTone tone;
  final bool dot, ring;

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
    final hairline = tone == StatusTone.neutral ? p.border : (ring ? Color.alphaBlend(dotColor.withValues(alpha: 0.35), bg) : null);
    return Semantics(
      container: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: Layout.tagHeight),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: hairline != null ? Border.all(color: hairline) : null),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot) ...[Container(width: 6, height: 6, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)), const SizedBox(width: 6)],
          Flexible(child: PbText(label, variant: TextVariant.caption, color: fg, maxLines: 1, maxScale: 1.4)),
        ]),
      ),
    );
  }
}

/// A count pill (20 dp, at least 20 wide, 600 tabular): "35" beside "Shops awaiting review".
class CountPill extends StatelessWidget {
  const CountPill({super.key, required this.count, this.tone = StatusTone.neutral});
  final Object count;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final (bg, fg) = switch (tone) {
      StatusTone.accent => (p.accentSubtle, p.accentText),
      StatusTone.success => (p.successSubtle, p.successText),
      StatusTone.warning => (p.warningSubtle, p.warningText),
      StatusTone.danger => (p.dangerSubtle, p.dangerText),
      StatusTone.neutral => (p.neutralSubtle, p.neutralText),
    };
    return ExcludeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: Layout.tagHeight, minWidth: Layout.tagHeight),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: tone == StatusTone.neutral ? Border.all(color: p.border) : null),
        child: PbText('$count', variant: TextVariant.captionStrong, color: fg, tabular: true, maxLines: 1, maxScale: 1.4),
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
/// safe area; the surface with a 1 px top border (the voltrack sticky bar).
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
      padding: EdgeInsets.fromLTRB(context.spacing.gutter, 12, context.spacing.gutter, (insetBottom ? (bottom > 12 ? bottom : 12) : 12) + 4),
      // The voltrack sticky bar: the surface with a 1 px border on top, a faint lift in light mode.
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
        boxShadow: context.isDark ? null : const [BoxShadow(color: Color(0x0D101828), offset: Offset(0, -2), blurRadius: 6)],
      ),
      // The bar runs edge to edge; its contents line up with the content column (720 dp) on tablets and foldables, as
      // the cards above it do.
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: contentMaxWidth - 2 * context.spacing.gutter),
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
        ),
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

/// A dashed rounded border (RN `borderStyle: "dashed"`), painted over its child; [radius] defaults to the card radius.
class DashedBorder extends StatelessWidget {
  const DashedBorder({super.key, required this.child, required this.color, this.radius, this.width = 1.5, this.dash = 6, this.gap = 4});
  final Widget child;
  final Color color;
  final double? radius;
  final double width, dash, gap;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _DashedRRectPainter(color: color, radius: radius ?? context.radii.card, strokeWidth: width, dash: dash, gap: gap),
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
