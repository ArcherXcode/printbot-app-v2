import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// Raised card with a brand icon tile (expoPrintbotApp CustomerHome.tsx `ShortcutCard`): "Checking your payment",
/// "Continue your order", "Print at … again".
class ShortcutCard extends StatelessWidget {
  const ShortcutCard({super.key, required this.icon, required this.title, required this.subtitle, required this.onPressed});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => PbCard(
        padded: false,
        semanticLabel: '$title, $subtitle',
        onPressed: onPressed,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              IconTile(icon, tone: TileTone.brand),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(title, variant: TextVariant.headline, maxLines: 2),
                  PbText(subtitle, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 2),
                ]),
              ),
              const SizedBox(width: 12),
              Icon(LucideIcons.chevron_right, size: 18, color: context.pb.textTertiary),
            ]),
          ),
        ),
      );
}

/// No location yet (`LocationNeeded`): why shops need one, then "Turn on location" (or "Open Settings" once it was
/// refused for good) and "Choose a city".
class LocationNeeded extends StatelessWidget {
  const LocationNeeded({super.key, required this.denied, required this.unavailable, required this.locating, required this.onTurnOn, required this.onOpenSettings, required this.onPickCity});
  final bool denied, unavailable, locating;
  final VoidCallback onTurnOn, onOpenSettings, onPickCity;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: PbCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const IconTile(LucideIcons.map_pin_off, tone: TileTone.warning),
              const SizedBox(width: 12),
              Expanded(
                child: PbText(
                  unavailable ? "We couldn't find your location. Try again or choose a city." : 'Shops are listed by distance. Turn on location or choose a city.',
                  variant: TextVariant.callout,
                  tone: TextTone.textSecondary,
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              denied
                  ? PbButton(label: 'Open Settings', size: ButtonSize.sm, onPressed: onOpenSettings)
                  : PbButton(label: 'Turn on location', size: ButtonSize.sm, loading: locating, onPressed: onTurnOn),
              PbButton(label: 'Choose a city', size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: onPickCity),
            ]),
          ]),
        ),
      );
}

/// The chosen service beside "Shops for photos", tapped to clear it (`clearChip`).
class ClearServiceChip extends StatelessWidget {
  const ClearServiceChip({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Pressable(
      semanticLabel: '$label chosen. Clear',
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed();
      },
      // hitSlop 12: the target reaches past the pill.
      builder: (context, pressed) => Padding(
        padding: const EdgeInsets.all(6),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: pressed ? 0.7 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: p.accentSubtle, borderRadius: BorderRadius.circular(999)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              PbText(label, variant: TextVariant.footnoteStrong, tone: TextTone.accentText, maxScale: 1.4),
              const SizedBox(width: 4),
              Icon(LucideIcons.x, size: 14, color: p.accentText),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A negative top margin (RN `marginTop: -n`): the child is drawn [by] points higher and takes that much less room,
/// so the cards below a brand header overlap its bottom edge. Taps reach the raised part too.
class PullUpBox extends SingleChildRenderObjectWidget {
  const PullUpBox({super.key, required this.by, required Widget super.child});
  final double by;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderPullUpBox(by);

  @override
  void updateRenderObject(BuildContext context, RenderPullUpBox renderObject) => renderObject.by = by;
}

class RenderPullUpBox extends RenderProxyBox {
  RenderPullUpBox(this._by);
  double _by;

  set by(double value) {
    if (value == _by) return;
    _by = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    size = constraints.constrain(Size(child.size.width, (child.size.height - _by).clamp(0, double.infinity)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null) context.paintChild(child!, offset.translate(0, -_by));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    if (!Rect.fromLTWH(0, -_by, size.width, size.height + _by).contains(position)) return false;
    return result.addWithPaintOffset(offset: Offset(0, -_by), position: position, hitTest: (result, transformed) => child.hitTest(result, position: transformed));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.translateByDouble(0, -_by, 0, 1);

  @override
  Rect get paintBounds => Rect.fromLTWH(0, -_by, size.width, size.height + _by);
}
