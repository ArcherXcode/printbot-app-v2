import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'coupons.dart';

const _statusTile = {'active': TileTone.success, 'scheduled': TileTone.brand, 'paused': TileTone.warning};

/// One coupon in a manage list (expoPrintbotApp components/coupons/CouponRows.tsx `CouponRow`): status tile · code and
/// status pill · what it says to customers · uses, discount given, "Code only" and the end date (and, [showShop], whose
/// offer it is). Tapping opens its actions. Inside a ListSection it draws its own separator ([separator] overrides).
class CouponRow extends StatelessWidget {
  const CouponRow({super.key, required this.coupon, required this.onPressed, this.showShop = false, this.format = formatPrice, this.separator});
  final Json coupon;
  final VoidCallback onPressed;
  final bool showShop;
  final bool? separator;

  /// `formatPrice` for shops, `formatMoneyFixed` for admin.
  final String Function(Object?) format;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final status = '${coupon['status'] ?? ''}';
    final badge = couponBadge(status);
    final facts = couponFacts(coupon, format);
    final live = status == 'active' || status == 'scheduled';
    final vendorName = asString(coupon['vendor_name']);
    final summary = '${coupon['summary'] ?? ''}';
    final showSeparator = separator ?? RowSeparator.of(context);
    final label = [coupon['code'], badge.label, showShop ? vendorName : null, summary, facts].where((part) => part != null && '$part'.isNotEmpty).join(', ');
    return Pressable(
      semanticLabel: label,
      semanticHint: 'Shows what you can do with it',
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed();
      },
      builder: (context, pressed) => ColoredBox(
        color: pressed ? p.surfaceSunken : p.surface,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IconTile(live || status == 'paused' ? LucideIcons.ticket_percent : LucideIcons.ticket_slash, tone: _statusTile[status] ?? TileTone.neutral, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: spaced([
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 24),
                    child: Row(children: [
                      Expanded(child: PbText('${coupon['code'] ?? ''}', variant: TextVariant.monoStrong, maxLines: 1)),
                      const SizedBox(width: 10),
                      // A pause or resume changes the pill in place.
                      AnimatedSwitcher(duration: Motion.of(context, Motion.press), child: Pill(key: ValueKey(badge.label), label: badge.label, tone: badge.tone)),
                    ]),
                  ),
                  if (showShop && vendorName != null) PbText(vendorName, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary, maxLines: 1),
                  PbText(summary, variant: TextVariant.subhead, tone: live ? TextTone.text : TextTone.textSecondary),
                  PbText(facts, variant: TextVariant.footnote, tone: TextTone.textTertiary, tabular: true),
                ], 3)),
              ),
              const SizedBox(width: 12),
              Icon(LucideIcons.ellipsis, size: 18, color: p.textTertiary),
            ]),
          ),
          if (showSeparator) Container(height: 0.6, margin: const EdgeInsets.only(left: 16 + 40 + 12), color: p.border),
        ]),
      ),
    );
  }
}
