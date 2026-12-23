import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'foundation.dart';
import 'icons.dart';

/// expoPrintbotApp components/ui/Button.tsx variants.
/// primary: brand fill, white 600 text (one per screen) · secondary: surface + border · tinted: brand-subtle fill ·
/// plain: text link · destructive: danger fill · destructiveSecondary: surface + danger text · success: success-subtle ·
/// onBrand: white fill + brand text · onBrandSecondary: brand-overlay fill + white text.
enum ButtonVariant { primary, secondary, tinted, plain, destructive, destructiveSecondary, success, onBrand, onBrandSecondary }

/// sm 32 (compact rows) · md 44 (default) · lg 48 (bottom bars, auth): built-in heights; a design file's
/// `components.button` changes them (the tap area stays at least 48 dp).
enum ButtonSize { sm, md, lg }

class PbButton extends StatelessWidget {
  const PbButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = ButtonVariant.primary,
    this.size = ButtonSize.md,
    this.icon,
    this.loading = false,
    this.fullWidth = false,
    this.semanticLabel,
    this.semanticHint,
    this.haptic,
  });

  final String label;
  final VoidCallback? onPressed;
  final ButtonVariant variant;
  final ButtonSize size;
  final IconData? icon;
  final bool loading, fullWidth;
  final String? semanticLabel, semanticHint;

  /// Light impact haptic; on by default for filled buttons.
  final bool? haptic;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final disabled = onPressed == null;
    final inactive = disabled || loading;
    // The on-brand variants belong on a brand surface; anywhere else (a page header's lead, since the voltrack header
    // has no brand band) they are the primary and secondary buttons.
    final onBrandSurface = SurfaceScope.of(context) == SurfaceLevel.brand;
    final variant = onBrandSurface
        ? this.variant
        : switch (this.variant) { ButtonVariant.onBrand => ButtonVariant.primary, ButtonVariant.onBrandSecondary => ButtonVariant.secondary, final v => v };
    final (bgColor, pressedBg, fgColor, borderColor) = switch (variant) {
      ButtonVariant.primary => (p.accent, p.accentPressed, p.onAccent, Colors.transparent),
      ButtonVariant.destructive => (p.danger, p.dangerPressed, p.onAccent, Colors.transparent),
      ButtonVariant.success => (p.successSubtle, p.successSubtle, p.successText, Colors.transparent),
      ButtonVariant.tinted => (p.accentSubtle, p.accentSubtle, p.accentText, Colors.transparent),
      ButtonVariant.secondary => (p.surface, p.surfaceSunken, p.text, p.borderStrong),
      ButtonVariant.destructiveSecondary => (p.surface, p.dangerSubtle, p.dangerText, p.borderStrong),
      ButtonVariant.onBrand => (p.onBrand, p.onBrandSecondary, p.brandSurface, Colors.transparent),
      ButtonVariant.onBrandSecondary => (p.brandOverlay, p.brandOverlay, p.onBrand, Colors.transparent),
      ButtonVariant.plain => (Colors.transparent, Colors.transparent, onBrandSurface ? p.onBrand : p.link, Colors.transparent),
    };
    // Disabled is RN's `opacity: 0.4` on the button, which Android applies to each view: the fill, the outline and the
    // label each fade on their own (a faint label on a pale fill), not as one composited layer.
    final dim = disabled && !loading;
    Color faded(Color c) => dim ? c.withValues(alpha: c.a * 0.4) : c;
    final bg = faded(bgColor), fg = faded(fgColor), border = faded(borderColor);
    final filled = variant == ButtonVariant.primary || variant == ButtonVariant.destructive || variant == ButtonVariant.onBrand;
    final plain = variant == ButtonVariant.plain;
    final tokens = context.design.button;
    final height = switch (size) { ButtonSize.sm => tokens.heightSm, ButtonSize.md => tokens.heightMd, ButtonSize.lg => tokens.heightLg };
    final hPad = plain ? 0.0 : switch (size) { ButtonSize.sm => tokens.paddingSm, ButtonSize.md => tokens.paddingMd, ButtonSize.lg => tokens.paddingLg };
    final textVariant = switch (size) { ButtonSize.sm => TextVariant.footnoteStrong, ButtonSize.md => TextVariant.calloutStrong, ButtonSize.lg => TextVariant.headline };
    final radius = tokens.shape == ButtonShape.pill ? PbRadii.pill : context.radii.control;
    final content = Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (icon != null) ...[Icon(icon, size: size == ButtonSize.sm ? 16 : 18, color: fg), const SizedBox(width: 6)],
      Flexible(
        child: PbText(label, variant: textVariant, color: fg, maxLines: 1, maxScale: 1.5, weight: fontWeightOf(tokens.labelWeight), semanticsLabel: semanticLabel),
      ),
    ]);
    return PressableScale(
      scaleTo: plain ? 1 : Motion.pressScale,
      semanticHint: semanticHint,
      onPressed: inactive
          ? null
          : () {
              if (haptic ?? filled) Haptics.tap();
              onPressed!();
            },
      // The drawn button keeps its size (32/44/50 pt, or text only); the tap area around it is at least 48 dp tall,
      // Android's minimum (Apple's is 44 pt), so the stores' accessibility checks pass.
      builder: (context, pressed, child) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: touchTarget),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 100),
            opacity: pressed && plain && !inactive ? 0.5 : 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              constraints: BoxConstraints(minHeight: plain ? 0 : height, minWidth: fullWidth ? double.infinity : 0),
              padding: EdgeInsets.symmetric(horizontal: hPad, vertical: plain ? 4 : 6),
              decoration: BoxDecoration(
                color: pressed && !inactive ? pressedBg : bg,
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: border),
              ),
              child: child,
            ),
          ),
        ),
      ),
      child: Stack(alignment: Alignment.center, children: [
        Opacity(
          opacity: loading ? 0 : 1,
          // RN's label doesn't shrink: it may run into the side padding (up to 4 pt from the edge) before it's cut.
          child: Center(widthFactor: fullWidth ? null : 1, heightFactor: 1, child: _SpillIntoPadding(extra: hPad > 4 ? 2 * (hPad - 4) : 0, child: content)),
        ),
        if (loading) SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: fg)),
      ]),
    );
  }
}

/// Lays its child out up to [extra] wider than the space it's given (when that's bounded) and centres it, so the
/// child may overflow into the padding around it; sizes itself to the given space.
class _SpillIntoPadding extends SingleChildRenderObjectWidget {
  const _SpillIntoPadding({required this.extra, super.child});
  final double extra;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSpillIntoPadding(extra);

  @override
  void updateRenderObject(BuildContext context, _RenderSpillIntoPadding renderObject) => renderObject.extra = extra;
}

class _RenderSpillIntoPadding extends RenderShiftedBox {
  _RenderSpillIntoPadding(this._extra) : super(null);
  double _extra;
  set extra(double value) {
    if (value == _extra) return;
    _extra = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final widened = constraints.hasBoundedWidth ? BoxConstraints(maxWidth: constraints.maxWidth + _extra, maxHeight: constraints.maxHeight) : constraints.loosen();
    child.layout(widened, parentUsesSize: true);
    size = constraints.constrain(child.size);
    (child.parentData! as BoxParentData).offset = Offset((size.width - child.size.width) / 2, (size.height - child.size.height) / 2);
  }
}

/// 44 pt icon-only button (expoPrintbotApp components/ui/IconButton.tsx). On brand surfaces the icon sits in a
/// 40 pt `brandOverlay` circle; [badge] draws the unread dot.
/// [header]: the page header's buttons (bell): the text colour, as the voltrack header draws them.
enum IconButtonTone { nav, plain, destructive, onBrand, header }

class PbIconButton extends StatelessWidget {
  const PbIconButton({super.key, required this.icon, required this.label, required this.onPressed, this.tone = IconButtonTone.plain, this.size = 22, this.badge = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final IconButtonTone tone;
  final double size;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // A page header's button on the header's blue: white in a darker circle.
    final onBrand = tone == IconButtonTone.onBrand || (tone == IconButtonTone.header && SurfaceScope.of(context) == SurfaceLevel.brand);
    final tint = switch (tone) {
      IconButtonTone.nav => p.link,
      IconButtonTone.destructive => p.dangerText,
      IconButtonTone.onBrand => p.onBrand,
      IconButtonTone.plain => p.textSecondary,
      IconButtonTone.header => onBrand ? p.onBrand : p.text,
    };
    return Pressable(
      semanticLabel: label,
      excludeChildSemantics: true,
      onPressed: onPressed == null
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      // RN's opacity (0.35 disabled, 0.6 pressed) on each view: the icon, its circle and the dot fade on their own.
      builder: (context, pressed) {
        final alpha = onPressed == null ? 0.35 : (pressed ? 0.6 : 1.0);
        Color faded(Color c) => c.withValues(alpha: c.a * alpha);
        final fg = faded(tint);
        return SizedBox(
          width: touchTarget,
          height: touchTarget,
          child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
            if (onBrand)
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: faded(p.brandOverlay), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(icon, size: size > 20 ? 20 : size, color: fg),
              )
            else
              Icon(icon, size: size, color: fg),
            if (badge)
              Positioned(
                top: onBrand ? 6 : 9,
                right: onBrand ? 6 : 9,
                child: Container(
                  width: onBrand ? 11 : 9,
                  height: onBrand ? 11 : 9,
                  decoration: BoxDecoration(
                    color: faded(p.danger),
                    shape: BoxShape.circle,
                    border: Border.all(color: faded(onBrand ? p.brandSurface : (tone == IconButtonTone.header ? p.surface : p.canvas)), width: onBrand ? 2 : 1.5),
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// Option chip (expoPrintbotApp components/ui/Chip.tsx): a pill; selected = brand ring + brand-subtle fill + strong
/// text (state never by colour alone). Chips with a hint line use a 14 pt radius. A design file's `components.chip`
/// sets the drawn height, side padding, outline, shape (rounded = the buttons-and-inputs radius) and the selected look
/// (filled = accent with text on accent); the tap area around the drawn chip stays at least 48 dp tall.
class PbChip extends StatelessWidget {
  const PbChip({super.key, required this.label, required this.onPressed, this.hint, this.selected = false, this.checkbox = false});
  final String label;
  final String? hint;
  final bool selected, checkbox;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // Resting: the voltrack secondary control, the surface with a `borderStrong` hairline, on a card or on the canvas.
    final restingBg = p.surface;
    final restingBorder = p.borderStrong;
    final tokens = context.design.chip;
    final filled = tokens.selectedStyle == ChipSelectedStyle.filled;
    final radius = tokens.shape == ChipShape.rounded ? context.radii.control : (hint != null ? 14.0 : PbRadii.pill);
    final selectedBg = filled ? p.accent : p.accentSubtle;
    final selectedTone = filled ? TextTone.onAccent : TextTone.accentText;
    return Pressable(
      semanticLabel: hint != null ? '$label, $hint' : label,
      excludeChildSemantics: true,
      selected: selected,
      onPressed: onPressed == null
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      // The drawn chip keeps its height; the tap area around it is at least 48 dp tall (Android's minimum).
      builder: (context, pressed) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: touchTarget),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: Opacity(
            opacity: onPressed == null ? 0.4 : 1,
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.press),
              curve: Motion.ease,
              constraints: BoxConstraints(minHeight: tokens.minHeight),
              padding: EdgeInsets.symmetric(horizontal: tokens.paddingX, vertical: 7),
              decoration: BoxDecoration(
                color: selected ? selectedBg : (pressed ? p.surfaceSunken : restingBg),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: selected ? p.accent : restingBorder, width: tokens.borderWidth),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(label, variant: selected ? TextVariant.subheadStrong : TextVariant.subhead, tone: selected ? selectedTone : TextTone.text, maxLines: 2),
                if (hint != null) ...[const SizedBox(height: 1), PbText(hint!, variant: TextVariant.caption, tone: selected ? selectedTone : TextTone.textTertiary, maxLines: 2)],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wrapping row of chips (or a horizontal scroller with the 16 pt gutter). Rows of chips are 8 dp apart where they are
/// drawn: each chip's tap area already holds the air above and below a chip drawn shorter than 48 dp.
class ChipGroup extends StatelessWidget {
  const ChipGroup({super.key, required this.children, this.scroll = false});
  final List<Widget> children;
  final bool scroll;

  @override
  Widget build(BuildContext context) => scroll
      ? SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: context.gutter,
          child: Row(children: [for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 8), children[i]]]),
        )
      : Wrap(spacing: 8, runSpacing: math.max(0, 8 - (touchTarget - context.design.chip.minHeight)), children: children);
}

/// Switch tinted with the brand colour (Material 3 proportions, compact). On: a brand track with a white thumb at
/// the end. Off: a sunken track with a tertiary-text outline and a smaller thumb of the same colour, so both states
/// read clearly in light and dark (the outline and the on track are at least 3:1 on the card). On a brand surface the
/// on track is green and off is `brandOverlay` with a light outline. Android paints a 40 × 24 track at the right edge
/// of a 48 × 48 tap target, so it lines up with the chevrons and values of the rows above and below it; iOS keeps the
/// large iOS-style switch. Disabled fades to 40 %, like RN.
class PbSwitch extends StatelessWidget {
  const PbSwitch({super.key, required this.value, required this.onChanged, required this.semanticLabel, this.onBrand = false});
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;
  final bool onBrand;

  void _change(bool next) {
    Haptics.select();
    onChanged!(next);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // The brand look only on a brand surface (see PbButton).
    final onBrand = this.onBrand && SurfaceScope.of(context) == SurfaceLevel.brand;
    final on = onBrand ? p.success : p.accent;
    final offTrack = onBrand ? p.brandOverlay : p.surfaceSunken;
    final offOutline = onBrand ? p.onBrandSecondary : p.textTertiary;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return Semantics(
        label: semanticLabel,
        child: Switch(
          value: value,
          onChanged: onChanged == null ? null : _change,
          activeTrackColor: on,
          activeThumbColor: Colors.white,
          inactiveTrackColor: onBrand ? p.brandOverlay : p.borderStrong,
          inactiveThumbColor: Colors.white,
          trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          thumbIcon: const WidgetStatePropertyAll(null),
          materialTapTargetSize: MaterialTapTargetSize.padded,
        ),
      );
    }
    final enabled = onChanged != null;
    return Semantics(
      container: true,
      label: semanticLabel,
      toggled: value,
      enabled: enabled,
      onTap: enabled ? () => _change(!value) : null,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => _change(!value) : null,
        // 48 × 48: Android's minimum tap target (store accessibility checks); the painted switch stays compact.
        child: SizedBox(
          width: touchTarget,
          height: touchTarget,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value ? 1 : 0),
            duration: Motion.of(context, Motion.press),
            curve: Motion.ease,
            builder: (context, t, _) => CustomPaint(
              painter: _SwitchPainter(t: t, on: on, offTrack: offTrack, offOutline: offOutline, onThumb: onBrand ? p.onBrand : p.onAccent, alpha: enabled ? 1 : 0.4),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Android switch: a 40 × 24 pill flush with the right edge of its box. Off: [offTrack] with a 2 dp [offOutline]
/// ring and a 12 dp thumb in the outline colour; on: an [on] track and an 18 dp [onThumb], 3 dp inside the end. The
/// colours, the thumb's size and its place move together as [t] goes from 0 to 1.
class _SwitchPainter extends CustomPainter {
  _SwitchPainter({required this.t, required this.on, required this.offTrack, required this.offOutline, required this.onThumb, required this.alpha});
  final double t, alpha;
  final Color on, offTrack, offOutline, onThumb;

  static const trackWidth = 40.0, trackHeight = 24.0, outline = 2.0, offThumb = 12.0, onThumbSize = 18.0;

  Color _faded(Color c) => c.withValues(alpha: c.a * alpha);

  @override
  void paint(Canvas canvas, Size size) {
    final track = Rect.fromLTWH(size.width - trackWidth, (size.height - trackHeight) / 2, trackWidth, trackHeight);
    final pill = RRect.fromRectAndRadius(track, const Radius.circular(trackHeight / 2));
    canvas.drawRRect(pill, Paint()..color = _faded(Color.lerp(offTrack, on, t)!));
    // The outline fades out as the track fills.
    final ring = Color.lerp(offOutline, on, t)!;
    canvas.drawRRect(
      pill.deflate(outline / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outline
        ..color = _faded(ring),
    );
    final diameter = offThumb + (onThumbSize - offThumb) * t;
    final inset = trackHeight / 2;
    final centre = Offset(track.left + inset + (trackWidth - 2 * inset) * t, track.center.dy);
    canvas.drawCircle(centre, diameter / 2, Paint()..color = _faded(Color.lerp(offOutline, onThumb, t)!));
  }

  @override
  bool shouldRepaint(_SwitchPainter old) =>
      old.t != t || old.on != on || old.offTrack != offTrack || old.offOutline != offOutline || old.onThumb != onThumb || old.alpha != alpha;
}

/// − value + stepper with long-press repeat (expoPrintbotApp components/ui/Stepper.tsx).
class PbStepper extends StatefulWidget {
  const PbStepper({super.key, required this.value, required this.onChanged, required this.label, this.min = 1, this.max = 999, this.compact = false});
  final int value, min, max;
  final ValueChanged<int> onChanged;

  /// Spoken name, e.g. "copies".
  final String label;
  final bool compact;

  @override
  State<PbStepper> createState() => _PbStepperState();
}

class _PbStepperState extends State<PbStepper> {
  Timer? _timer;
  late int _value = widget.value;

  @override
  void didUpdateWidget(PbStepper old) {
    super.didUpdateWidget(old);
    _value = widget.value;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _step(int delta) {
    final next = (_value + delta).clamp(widget.min, widget.max);
    if (next == _value) {
      _timer?.cancel();
      return;
    }
    _value = next;
    Haptics.select();
    widget.onChanged(next);
  }

  Widget _button(int delta) {
    final p = context.pb;
    final enabled = delta < 0 ? widget.value > widget.min : widget.value < widget.max;
    final height = widget.compact ? 32.0 : 36.0;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${delta < 0 ? 'Fewer' : 'More'} ${widget.label}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => _step(delta) : null,
        onLongPressStart: enabled ? (_) => _timer = Timer.periodic(const Duration(milliseconds: 110), (_) => _step(delta)) : null,
        onLongPressEnd: (_) => _timer?.cancel(),
        child: SizedBox(
          width: 46,
          height: height,
          child: Opacity(opacity: enabled ? 1 : 0.3, child: Icon(delta < 0 ? LucideIcons.minus : LucideIcons.plus, size: 18, color: p.accentText)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      container: true,
      label: widget.label,
      value: '${widget.value} ${widget.label}',
      increasedValue: '${(widget.value + 1).clamp(widget.min, widget.max)} ${widget.label}',
      decreasedValue: '${(widget.value - 1).clamp(widget.min, widget.max)} ${widget.label}',
      onIncrease: () => _step(1),
      onDecrease: () => _step(-1),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28),
          child: ExcludeSemantics(child: PbText('${widget.value}', variant: TextVariant.bodyStrong, tabular: true, align: TextAlign.right)),
        ),
        const SizedBox(width: 12),
        Container(
          decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(999)),
          clipBehavior: Clip.antiAlias,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _button(-1),
            Container(width: 0.6, height: 18, color: p.borderStrong),
            _button(1),
          ]),
        ),
      ]),
    );
  }
}

class Segment<T> {
  const Segment(this.value, this.label, {this.count, this.semanticLabel});
  final T value;
  final String label;
  final int? count;
  final String? semanticLabel;
}

/// Segmented control in the voltrack language (reactPrintbotDashboard docs/design-system.md §0.7): a pill track with a
/// `border` hairline (`surfaceSunken` on a card, the surface on the canvas), 4 dp inside it; **the chosen segment is the
/// filled brand pill** with white 600 text, and it slides between segments. Each segment is a 48 dp tap target (store
/// checks); counts in tabular figures ("New 3"). A [value] that isn't one of the segments (a filter chosen elsewhere,
/// admin "Not collected") selects none: the pill fades out.
class SegmentedControl<T> extends StatelessWidget {
  const SegmentedControl({super.key, required this.segments, required this.value, required this.onChanged, this.semanticLabel});
  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  static const _inset = 4.0;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final onCanvas = SurfaceScope.of(context) == SurfaceLevel.canvas;
    final track = onCanvas ? p.surface : p.surfaceSunken;
    final dense = segments.length >= 4 && segments.any((s) => s.count != null || s.label.length > 9);
    final found = segments.indexWhere((s) => s.value == value);
    final index = found < 0 ? 0 : found;
    return Semantics(
      label: semanticLabel,
      container: true,
      // Segments fill the track's height (48 dp tap targets, store checks); the pill sits 4 dp inside it.
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: _inset - 1),
        decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(999), border: Border.all(color: p.border)),
        child: LayoutBuilder(builder: (context, constraints) {
          final width = (constraints.maxWidth - 2 * (segments.length - 1)) / segments.length;
          return Stack(children: [
            // The filled pill slides to the selected segment (200 ms ease-out).
            AnimatedPositioned(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              curve: Motion.ease,
              left: index * (width + 2),
              top: _inset - 1,
              bottom: _inset - 1,
              width: width,
              child: AnimatedOpacity(
                duration: Motion.of(context, Motion.press),
                opacity: found < 0 ? 0 : 1,
                child: Container(decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(999))),
              ),
            ),
            Row(children: [
              for (var i = 0; i < segments.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(child: _segment(context, segments[i], dense)),
              ],
            ]),
          ]);
        }),
      ),
    );
  }

  Widget _segment(BuildContext context, Segment<T> s, bool dense) {
    final active = s.value == value;
    final base = dense ? (active ? TextVariant.footnoteStrong : TextVariant.footnote) : (active ? TextVariant.subheadStrong : TextVariant.subheadStrong);
    final p = context.pb;
    final fg = active ? p.onAccent : p.textSecondary;
    return Semantics(
      button: true,
      selected: active,
      label: s.semanticLabel ?? (s.count != null ? '${s.label}, ${s.count}' : s.label),
      excludeSemantics: true,
      onTap: () => onChanged(s.value),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (active) return;
          Haptics.select();
          onChanged(s.value);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: touchTarget),
          padding: EdgeInsets.symmetric(horizontal: dense ? 4 : 8, vertical: 9),
          alignment: Alignment.center,
          // Large text: a label that doesn't fit shrinks to the segment's width (iOS's adjustsFontSizeToFitWidth)
          // instead of being cut short ("Accept…") or broken inside a word.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedDefaultTextStyle(
              duration: Motion.of(context, Motion.press),
              style: PbText.styleOf(context, base, color: fg).copyWith(fontWeight: active ? FontWeight.w600 : FontWeight.w500),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: s.label),
                  if (s.count != null)
                    TextSpan(
                      text: ' ${s.count}',
                      style: PbText.styleOf(context, dense ? TextVariant.footnoteStrong : TextVariant.subheadStrong, color: active ? p.onAccent : p.textTertiary, tabular: true),
                    ),
                ]),
                maxLines: 1,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A list screen's tabs (All · In progress · Past, New · Accepted · Printing · Ready): the segmented control on the
/// canvas in the gutter, with no card around it.
class SegmentBar<T> extends StatelessWidget {
  const SegmentBar({super.key, required this.segments, required this.value, required this.onChanged, this.semanticLabel});
  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: SegmentedControl<T>(segments: segments, value: value, onChanged: onChanged, semanticLabel: semanticLabel),
      );
}

/// Input (expoPrintbotApp components/ui/TextField.tsx; the voltrack input): label above, the controls' radius, the surface
/// with a 1 px `borderStrong` hairline; focus = a 2 dp brand ring; error = danger ring + message. The field is its own
/// accessibility item.
///
/// The text field fills the box, at least 48 dp tall (Android's minimum tap target): a tap anywhere on the box (but on
/// its icon or the password eye) focuses it, and the screen reader's box is the field. The ring is drawn over the box's edge, so it never pushes the
/// field in. A design file's `components.input` sets the minimum height (above 48 dp), the side padding and the ring.
class PbTextField extends StatefulWidget {
  const PbTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hideLabel = false,
    this.error,
    this.hint,
    this.placeholder,
    this.icon,
    this.glyph,
    this.password = false,
    this.mono = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.onChanged,
    this.autofillHints,
    this.textCapitalization = TextCapitalization.none,
    this.maxLines = 1,
    this.maxLength,
    this.enabled = true,
    this.autofocus = false,
    this.trailing,
    this.focusNode,
    this.inputFormatters,
  });

  final String label;
  final TextEditingController controller;
  final bool hideLabel, password, mono, enabled, autofocus;
  final String? error, hint, placeholder;
  final IconData? icon;

  /// A drawn icon instead of [icon] ([building2Glyph]).
  final IconGlyph? glyph;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted, onChanged;
  final Iterable<String>? autofillHints;
  final TextCapitalization textCapitalization;
  final int? maxLines, maxLength;
  final Widget? trailing;
  final FocusNode? focusNode;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<PbTextField> createState() => _PbTextFieldState();
}

class _PbTextFieldState extends State<PbTextField> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  bool _hidden = true;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final focused = _focus.hasFocus;
    final error = widget.error != null && widget.error!.isNotEmpty;
    final multiline = (widget.maxLines ?? 2) > 1;
    final tokens = context.design.input;
    // The voltrack input: the surface with a 1 px `borderStrong` hairline; a 2 dp brand ring when focused, danger on
    // an error.
    final ring = error ? p.danger : (focused ? p.accent : p.borderStrong);
    final borderWidth = error || focused ? tokens.focusRingWidth : 1.0;
    final bg = !widget.enabled ? p.surfaceSunken : p.surface;
    final inputStyle = widget.mono
        ? PbText.styleOf(context, TextVariant.monoStrong, color: widget.enabled ? p.text : p.textSecondary).copyWith(fontSize: 18, letterSpacing: 2)
        : PbText.styleOf(context, TextVariant.body, color: widget.enabled ? p.text : p.textSecondary);
    // One line of text at the reader's text size, centred in a field at least as tall as the design's minimum and the
    // 48 dp tap target; the text keeps at least the 2 dp ring plus 11 dp above and below as it grows.
    final lineHeight = MediaQuery.textScalerOf(context).scale(inputStyle.fontSize!) * (inputStyle.height ?? 1);
    final fieldHeight = math.max(tokens.minHeight, touchTarget);
    final vPad = multiline ? 12.0 : math.max(tokens.focusRingWidth + 11, (fieldHeight - lineHeight) / 2);
    // The content starts the ring's width plus the side padding in from the edge, whichever ring is drawn; a password
    // field's eye sits in a 48 dp box whose icon keeps the place it had in the old 32 dp box.
    final inset = tokens.paddingX + tokens.focusRingWidth;
    final endInset = widget.password ? math.max(0.0, inset - (touchTarget - 32) / 2) : inset;
    // Where nothing sits beside the text, the text field itself takes the inset, so the whole box is the field.
    final leading = widget.icon != null || widget.glyph != null;
    final trailing = widget.password || widget.trailing != null;
    final shape = BorderRadius.circular(context.radii.control);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (!widget.hideLabel) ...[ExcludeSemantics(child: PbText(widget.label, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary)), const SizedBox(height: 6)],
      AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        curve: Motion.ease,
        constraints: BoxConstraints(minHeight: multiline ? 104 : fieldHeight),
        padding: EdgeInsetsDirectional.only(start: leading ? inset : 0, end: trailing ? endInset : 0),
        decoration: BoxDecoration(color: bg, borderRadius: shape),
        foregroundDecoration: BoxDecoration(borderRadius: shape, border: Border.all(color: ring, width: borderWidth)),
        child: Row(crossAxisAlignment: multiline ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          if (widget.icon != null || widget.glyph != null) ...[
            Padding(
              padding: EdgeInsets.only(top: multiline ? 14 : 0),
              child: widget.glyph != null ? widget.glyph!(focused ? p.accent : p.textTertiary, 18) : Icon(widget.icon, size: 18, color: focused ? p.accent : p.textTertiary),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Semantics(
              container: true,
              label: widget.label,
              hint: widget.error ?? widget.hint,
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                enabled: widget.enabled,
                autofocus: widget.autofocus,
                obscureText: widget.password && _hidden,
                keyboardType: widget.keyboardType,
                textInputAction: widget.textInputAction,
                onSubmitted: widget.onSubmitted,
                onChanged: widget.onChanged,
                autofillHints: widget.autofillHints,
                textCapitalization: widget.textCapitalization,
                maxLines: widget.password ? 1 : widget.maxLines,
                minLines: multiline ? 4 : null,
                maxLength: widget.maxLength,
                inputFormatters: widget.inputFormatters,
                cursorColor: p.accent,
                style: inputStyle,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  counterText: '',
                  hintText: widget.placeholder,
                  hintStyle: inputStyle.copyWith(color: p.textTertiary, letterSpacing: widget.mono ? 2 : null),
                  contentPadding: EdgeInsetsDirectional.only(start: leading ? 0 : inset, end: trailing ? 0 : inset, top: vPad, bottom: vPad),
                ),
              ),
            ),
          ),
          if (widget.password)
            Semantics(
              button: true,
              label: _hidden ? 'Show password' : 'Hide password',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _hidden = !_hidden),
                // 48 × 48 (Android's minimum tap target), the icon where it was.
                child: SizedBox(width: touchTarget, height: touchTarget, child: Icon(_hidden ? LucideIcons.eye_off : LucideIcons.eye, size: 18, color: p.textTertiary)),
              ),
            ),
          ?widget.trailing,
        ]),
      ),
      if (error) ...[
        const SizedBox(height: 6),
        Semantics(liveRegion: true, child: PbText(widget.error!, variant: TextVariant.footnote, tone: TextTone.dangerText)),
      ] else if (widget.hint != null) ...[
        const SizedBox(height: 6),
        PbText(widget.hint!, variant: TextVariant.footnote, tone: TextTone.textTertiary),
      ],
    ]);
  }
}

/// A message box that starts one line tall and grows with the text up to 140 pt, then scrolls (the support and admin
/// ticket reply boxes, RN `<TextInput multiline style={{ minHeight: 44, maxHeight: 140 }}>`): the §4 filled input,
/// sunken fill at rest, white fill and a 2 pt brand ring while typing. No label above it; [semanticLabel] names it. As
/// [PbTextField], the text field fills the box, at least 48 dp tall, and the ring is drawn over its edge.
class GrowingTextField extends StatefulWidget {
  const GrowingTextField({
    super.key,
    required this.controller,
    required this.placeholder,
    required this.semanticLabel,
    this.onChanged,
    this.maxLength = 5000,
    this.focusNode,
    this.textCapitalization = TextCapitalization.sentences,
    this.inputFormatters = const [],
  });
  final TextEditingController controller;
  final String placeholder, semanticLabel;
  final ValueChanged<String>? onChanged;
  final int? maxLength;

  /// After the length limit (the chat's line limit).
  final List<TextInputFormatter> inputFormatters;
  final FocusNode? focusNode;
  final TextCapitalization textCapitalization;

  @override
  State<GrowingTextField> createState() => _GrowingTextFieldState();
}

class _GrowingTextFieldState extends State<GrowingTextField> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final focused = _focus.hasFocus;
    final style = PbText.styleOf(context, TextVariant.body);
    final tokens = context.design.input;
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1);
    final fieldHeight = math.max(tokens.minHeight, touchTarget);
    final vPad = math.max(tokens.focusRingWidth + 10, (fieldHeight - lineHeight) / 2);
    final shape = BorderRadius.circular(context.radii.control);
    return AnimatedContainer(
      duration: Motion.of(context, Motion.press),
      curve: Motion.ease,
      constraints: BoxConstraints(minHeight: fieldHeight, maxHeight: math.max(140, fieldHeight)),
      decoration: BoxDecoration(color: p.surface, borderRadius: shape),
      foregroundDecoration: BoxDecoration(borderRadius: shape, border: Border.all(color: focused ? p.accent : p.borderStrong, width: focused ? tokens.focusRingWidth : 1)),
      child: Semantics(
        container: true,
        label: widget.semanticLabel,
        child: TextField(
          controller: widget.controller,
          focusNode: _focus,
          minLines: 1,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textCapitalization: widget.textCapitalization,
          inputFormatters: [if (widget.maxLength != null) LengthLimitingTextInputFormatter(widget.maxLength), ...widget.inputFormatters],
          cursorColor: p.accent,
          style: style,
          onChanged: widget.onChanged,
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: widget.placeholder,
            hintStyle: style.copyWith(color: p.textTertiary),
            contentPadding: EdgeInsets.symmetric(horizontal: tokens.paddingX + tokens.focusRingWidth, vertical: vPad),
          ),
        ),
      ),
    );
  }
}

/// Search field (expoPrintbotApp components/ui/SearchField.tsx; the voltrack search): magnifier, clear button, the
/// surface with a `borderStrong` hairline and the inputs' radius. On a brand surface it is the earlier pill on
/// `brandOverlay` with white text.
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.placeholder,
    this.onChanged,
    this.onSubmitted,
    this.onBrand,
    this.focusNode,
    this.textCapitalization = TextCapitalization.none,
  });
  final TextEditingController controller;

  /// Expo's `autoCapitalize` (default "none"); place searches use `words`.
  final TextCapitalization textCapitalization;
  final String placeholder;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool? onBrand;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // The same white field on the header's blue as on the canvas, like the sign-in sheet on its blue.
    final brand = onBrand ?? false;
    final bg = brand ? p.brandOverlay : p.surface;
    final fg = brand ? p.onBrand : p.text;
    final muted = brand ? p.onBrandSecondary : p.textTertiary;
    final style = PbText.styleOf(context, TextVariant.body, color: fg);
    return Semantics(
      container: true,
      textField: true,
      label: placeholder,
      child: Container(
        // 48 dp: the field itself is the tap target (store accessibility checks).
        constraints: const BoxConstraints(minHeight: touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        // The voltrack search field: the inputs' radius and `borderStrong` hairline.
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(brand ? 999 : context.radii.control),
          border: brand ? null : Border.all(color: p.borderStrong),
        ),
        child: Row(children: [
          Icon(LucideIcons.search, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => TextField(
                controller: controller,
                focusNode: focusNode,
                textCapitalization: textCapitalization,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                cursorColor: brand ? p.onBrand : p.accent,
                style: style,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: placeholder,
                  hintStyle: style.copyWith(color: muted),
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => controller.text.isEmpty
                ? const SizedBox.shrink()
                : Semantics(
                    button: true,
                    label: 'Clear search',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        controller.clear();
                        onChanged?.call('');
                        onSubmitted?.call('');
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(color: muted, shape: BoxShape.circle),
                          child: Icon(LucideIcons.x, size: 11, color: brand ? p.brandSurface : p.surface),
                        ),
                      ),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
