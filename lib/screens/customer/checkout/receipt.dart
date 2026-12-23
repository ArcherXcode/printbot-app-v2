import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// expoPrintbotApp components/checkout/Receipt.tsx.

const _notch = 20.0;

/// The receipt's tear line: a dashed rule between two half-circle notches cut from the card's edges (the pickup
/// ticket's motif). A direct child of a card with no horizontal padding.
class Perforation extends StatelessWidget {
  const Perforation({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final border = context.isDark ? p.border : null;
    return ExcludeSemantics(
      child: SizedBox(
        height: _notch,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(left: _notch * 0.75, right: _notch * 0.75, top: 0, bottom: 0, child: CustomPaint(painter: _DashPainter(p.borderStrong))),
          Positioned(
            left: -1,
            top: 0,
            width: _notch / 2 + 1,
            height: _notch,
            child: ClipRect(child: OverflowBox(alignment: Alignment.centerRight, maxWidth: _notch, child: _Hole(color: p.canvas, border: border))),
          ),
          Positioned(
            right: -1,
            top: 0,
            width: _notch / 2 + 1,
            height: _notch,
            child: ClipRect(child: OverflowBox(alignment: Alignment.centerLeft, maxWidth: _notch, child: _Hole(color: p.canvas, border: border))),
          ),
        ]),
      ),
    );
  }
}

class _Hole extends StatelessWidget {
  const _Hole({required this.color, this.border});
  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) => Container(
        width: _notch,
        height: _notch,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: border != null ? Border.all(color: border!) : null),
      );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    final y = size.height / 2;
    for (double x = 0; x < size.width; x += 11) {
      canvas.drawLine(Offset(x, y), Offset((x + 6).clamp(0, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// Small section title inside the receipt ("Files (3)" · Edit).
class ReceiptHeading extends StatelessWidget {
  const ReceiptHeading({super.key, required this.title, this.actionLabel, this.onAction, this.actionSemanticLabel});
  final String title;
  final String? actionLabel, actionSemanticLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: PbText(title, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary))),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 12),
            Pressable(
              semanticLabel: actionSemanticLabel ?? actionLabel,
              excludeChildSemantics: true,
              onPressed: () {
                Haptics.select();
                onAction!();
              },
              // The same tap area, with the text on the trailing edge the amounts below line up to.
              builder: (context, pressed) => Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
                child: Opacity(opacity: pressed ? 0.5 : 1, child: PbText(actionLabel!, variant: TextVariant.subheadStrong, tone: TextTone.link)),
              ),
            ),
          ],
        ]),
      );
}

/// End-to-end encryption notice for legal documents, in the Legal documents colour: a lock tile, a title and one line.
class EncryptedBanner extends StatelessWidget {
  const EncryptedBanner({super.key, required this.shopName, this.title = 'End-to-end encrypted'});
  final String shopName, title;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tint = context.service(ServiceKey.legal);
    return Padding(
      padding: context.gutter,
      child: Semantics(
        container: true,
        label: '$title. Only you and $shopName can open it. Deleted after 24 hours.',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(context.radii.panel)),
          child: Row(children: [
            IconTile(LucideIcons.lock_keyhole, tone: TileTone.legal, size: 36, iconSize: 18, background: context.isDark ? p.brandOverlay : p.surface),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(title, variant: TextVariant.subheadStrong, color: tint.fg),
                PbText('Only you and $shopName can open it. Deleted after 24 hours.', variant: TextVariant.subhead),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
