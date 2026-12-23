import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';

/// expoPrintbotApp lib/haptics.ts: small, safe haptic wrappers.
abstract final class Haptics {
  /// Primary actions and taps on big targets.
  static void tap() => HapticFeedback.lightImpact();

  /// Chips, steppers, toggles.
  static void select() => HapticFeedback.selectionClick();

  /// Confirmed transitions (payment done, code verified).
  static void success() => HapticFeedback.mediumImpact();
  static void warning() => HapticFeedback.mediumImpact();
  static void error() => HapticFeedback.heavyImpact();
}

/// §3.6 motion: 150–200 ms ease-out, press scale 0.98, sheets 250 ms, no bounce, honour Reduce Motion.
abstract final class Motion {
  static const press = Duration(milliseconds: 150);
  static const sheet = Duration(milliseconds: 250);
  static const pressScale = 0.98;
  static const ease = Curves.easeOutCubic;

  /// True when the user asked the OS to reduce motion (Android "Remove animations").
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  static Duration of(BuildContext context, Duration value) => reduced(context) ? Duration.zero : value;
}

/// Depth in the voltrack language (reactPrintbotDashboard docs/design-system.md §0.4): every card has a 1 px `border`
/// ring; light mode adds the faint `shadow-card` under it (0 1 2, 5 %), dark mode none. A design file's
/// `components.card.style: outlined` drops the shadow too.
abstract final class Depth {
  static const _ink = Color(0xFF121826);
  static const _cardShadow = Color(0xFF101828);

  static bool _outlined(BuildContext context) => context.design.card.style == CardStyle.outlined;

  static List<BoxShadow> raisedShadow(BuildContext context) => context.isDark || _outlined(context)
      ? const []
      : [BoxShadow(color: _cardShadow.withValues(alpha: 0.05), offset: const Offset(0, 1), blurRadius: 2)];

  static Border? raisedBorder(BuildContext context) => Border.all(color: context.pb.border);

  /// Toasts, floating menus, sheets: overlay shadow in light mode, none in dark mode.
  static List<BoxShadow> overlayShadow(BuildContext context) =>
      context.isDark ? const [] : [BoxShadow(color: _ink.withValues(alpha: 0.16), offset: const Offset(0, 12), blurRadius: 26)];

  /// [radius] defaults to the design's card radius.
  static BoxDecoration raised(BuildContext context, {Color? color, double? radius}) => BoxDecoration(
        color: color ?? context.pb.surface,
        borderRadius: BorderRadius.circular(radius ?? context.radii.card),
        boxShadow: raisedShadow(context),
        border: raisedBorder(context),
      );

  /// For a card that clips its content: the fill and shadow only; draw the outline with [outline] as the container's
  /// `foregroundDecoration`, so rows painted to the edge don't hide its rounded corners.
  static BoxDecoration raisedFill(BuildContext context, {Color? color, double? radius}) =>
      BoxDecoration(color: color ?? context.pb.surface, borderRadius: BorderRadius.circular(radius ?? context.radii.card), boxShadow: raisedShadow(context));

  /// The outline drawn above a card's content (null when there is none: light mode's raised cards).
  static BoxDecoration? outline(BuildContext context, BoxBorder? border, {double? radius}) =>
      border == null ? null : BoxDecoration(borderRadius: BorderRadius.circular(radius ?? context.radii.card), border: border);
}

extension BrightnessX on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

/// What a control sits on (expoPrintbotApp components/ui/Surface.tsx). Filled inputs, chips and segmented tracks use
/// `surfaceSunken` on a card, but that fill nearly vanishes on the light canvas, so there they switch to a white
/// fill + border. Cards, list sections, sheets and the auth card provide "surface".
enum SurfaceLevel { canvas, surface, brand }

class SurfaceScope extends InheritedWidget {
  const SurfaceScope({super.key, required this.level, required super.child});
  final SurfaceLevel level;

  static SurfaceLevel of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SurfaceScope>()?.level ?? SurfaceLevel.canvas;

  @override
  bool updateShouldNotify(SurfaceScope oldWidget) => oldWidget.level != level;
}

/// Colours a text can take (the RN Text `color` prop).
enum TextTone {
  text,
  textSecondary,
  textTertiary,
  accent,
  accentText,
  link,
  successText,
  warningText,
  dangerText,
  neutralText,
  onAccent,
  onBrand,
  onBrandSecondary;

  Color of(Palette p) => switch (this) {
        text => p.text,
        textSecondary => p.textSecondary,
        textTertiary => p.textTertiary,
        accent => p.accent,
        accentText => p.accentText,
        link => p.link,
        successText => p.successText,
        warningText => p.warningText,
        dangerText => p.dangerText,
        neutralText => p.neutralText,
        onAccent => p.onAccent,
        onBrand => p.onBrand,
        onBrandSecondary => p.onBrandSecondary,
      };
}

const _big = {TextVariant.largeTitle, TextVariant.brandHeadline, TextVariant.title1, TextVariant.kpi, TextVariant.code};

/// The only text primitive screens use (expoPrintbotApp components/ui/Text.tsx): the mobile type scale in Inter,
/// tabular figures for money, counts, codes and times. Dynamic Type stays on, capped (1.3 for display sizes, 1.8
/// otherwise) so headers and dense rows never clip.
class PbText extends StatelessWidget {
  const PbText(
    this.text, {
    super.key,
    this.variant = TextVariant.body,
    this.tone = TextTone.text,
    this.color,
    this.align,
    this.maxLines,
    this.tabular = false,
    this.overflow,
    this.semanticsLabel,
    this.weight,
    this.maxScale,
  });

  final String text;
  final TextVariant variant;
  final TextTone tone;

  /// Overrides [tone] (service colours, badge colours).
  final Color? color;
  final TextAlign? align;
  final int? maxLines;
  final bool tabular;
  final TextOverflow? overflow;
  final String? semanticsLabel;
  final FontWeight? weight;
  final double? maxScale;

  static TextStyle styleOf(BuildContext context, TextVariant variant, {Color? color, bool tabular = false, FontWeight? weight}) {
    var style = context.design.typeScale[variant]!.copyWith(color: color ?? context.pb.text);
    if (weight != null) style = style.copyWith(fontWeight: weight);
    if (tabular) style = style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return style;
  }

  /// On a brand surface the text colours are the brand's: white, and the pale blue for everything quieter.
  TextTone _toneOn(BuildContext context) => switch (tone) {
        TextTone.text || TextTone.textSecondary || TextTone.textTertiary when SurfaceScope.of(context) == SurfaceLevel.brand =>
          tone == TextTone.text ? TextTone.onBrand : TextTone.onBrandSecondary,
        _ => tone,
      };

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxScale ?? (_big.contains(variant) ? 1.3 : 1.8));
    return Text(
      text,
      style: styleOf(context, variant, color: color ?? _toneOn(context).of(context.pb), tabular: tabular, weight: weight),
      textAlign: align,
      maxLines: maxLines,
      overflow: overflow ?? (maxLines != null ? TextOverflow.ellipsis : null),
      semanticsLabel: semanticsLabel,
      textScaler: scaler,
    );
  }
}

/// Pressable with the v4 press feedback (expoPrintbotApp components/ui/PressableScale.tsx): a 150 ms ease-out scale
/// to 0.98, none with Reduce Motion. [builder] gets the pressed state for pressed colours.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onPressed,
    this.onLongPress,
    this.scaleTo = Motion.pressScale,
    this.builder,
    this.semanticLabel,
    this.semanticHint,
    this.button = true,
    this.excludeChildSemantics = false,
    this.selected,
  });

  final Widget child;
  final VoidCallback? onPressed, onLongPress;
  final double scaleTo;

  /// Read out as "selected" (accessibilityState.selected); null says nothing.
  final bool? selected;
  final Widget Function(BuildContext context, bool pressed, Widget child)? builder;
  final String? semanticLabel, semanticHint;
  final bool button, excludeChildSemantics;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: Motion.press, reverseDuration: Motion.press);
  late final _scale = Tween<double>(begin: 1, end: widget.scaleTo).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutQuad));
  bool _pressed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _set(bool pressed) {
    if (widget.onPressed == null && widget.onLongPress == null) return;
    setState(() => _pressed = pressed);
    if (Motion.reduced(context) || widget.scaleTo == 1) return;
    pressed ? _controller.forward() : _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null || widget.onLongPress != null;
    final child = widget.builder?.call(context, _pressed, widget.child) ?? widget.child;
    return Semantics(
      container: true,
      // A disabled button is still a button, read as dimmed (accessibilityState.disabled).
      button: widget.button,
      enabled: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      excludeSemantics: widget.excludeChildSemantics,
      onTap: widget.onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onPressed,
        onLongPress: widget.onLongPress,
        child: ScaleTransition(scale: _scale, child: child),
      ),
    );
  }
}

/// A plain pressable for rows and small targets: no scale, a pressed state for background or opacity changes.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.builder, this.onPressed, this.onLongPress, this.semanticLabel, this.semanticHint, this.button = true, this.excludeChildSemantics = false, this.selected});
  final Widget Function(BuildContext context, bool pressed) builder;
  final VoidCallback? onPressed, onLongPress;
  final String? semanticLabel, semanticHint;
  final bool button, excludeChildSemantics;
  final bool? selected;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null || widget.onLongPress != null;
    final child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      onTap: widget.onPressed,
      onLongPress: widget.onLongPress,
      child: widget.builder(context, _pressed),
    );
    return Semantics(
      container: true,
      button: widget.button && enabled,
      enabled: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      excludeSemantics: widget.excludeChildSemantics,
      onTap: widget.onPressed,
      child: child,
    );
  }
}

// The screen gutter (16 dp built in, mobile gutters §3.6) is a design token: `context.gutter` (lib/core/theme/app_theme.dart).

/// A vertical column with RN-style `gap` between non-null children.
class Gap extends StatelessWidget {
  const Gap(this.size, {super.key});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size);
}

List<Widget> spaced(Iterable<Widget?> children, double gap) {
  final list = children.whereType<Widget>().toList();
  return [
    for (var i = 0; i < list.length; i++) ...[if (i > 0) SizedBox(height: gap, width: gap), list[i]],
  ];
}

/// One line of text cut in the middle only when it doesn't fit ("Quarterly rep…ort-final.pdf", "pay_N4x…Yz9Q"), as RN's
/// `ellipsizeMode="middle"` does for file names and ids: it measures the real width it's given at the actual style
/// and text scale.
class MiddleText extends StatelessWidget {
  const MiddleText(this.text, {super.key, this.variant = TextVariant.body, this.tone = TextTone.text, this.weight, this.tabular = false});
  final String text;
  final TextVariant variant;
  final TextTone tone;
  final FontWeight? weight;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final style = PbText.styleOf(context, variant, color: tone.of(context.pb), weight: weight, tabular: tabular);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8);
    return LayoutBuilder(builder: (context, constraints) {
      String shown = text;
      bool fits(String value) {
        final painter = TextPainter(text: TextSpan(text: value, style: style), maxLines: 1, textDirection: Directionality.of(context), textScaler: scaler)
          ..layout(maxWidth: double.infinity);
        final ok = painter.width <= constraints.maxWidth;
        painter.dispose();
        return ok;
      }

      if (constraints.maxWidth.isFinite && !fits(text)) {
        // Longest cut that fits, keeping as much of the end (the extension) as of the start.
        var low = 0, high = text.length;
        while (low < high) {
          final mid = (low + high + 1) ~/ 2;
          final head = (mid / 2).ceil();
          final candidate = '${text.substring(0, head)}…${text.substring(text.length - (mid - head))}';
          if (fits(candidate)) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
        final head = (low / 2).ceil();
        shown = '${text.substring(0, head)}…${text.substring(text.length - (low - head))}';
      }
      return Text(shown, style: style, maxLines: 1, softWrap: false, overflow: TextOverflow.clip, textScaler: scaler, semanticsLabel: text);
    });
  }
}
