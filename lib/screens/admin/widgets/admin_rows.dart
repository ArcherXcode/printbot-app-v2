import 'package:flutter/material.dart';

import '../../../core/api/json.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../data/admin_format.dart';

/// Admin order row (expoPrintbotApp components/admin/AdminOrderRow.tsx, §4 order row, dense): service-coloured icon
/// tile, customer, amount, mono ref · shop · service · items, status pill and time (with the refund state when it adds
/// information). Drawn as a row inside a grouped card.
class AdminOrderRow extends StatelessWidget {
  const AdminOrderRow({super.key, required this.order, required this.onPressed, this.showShop = true, this.separator = false});
  final Json order;
  final VoidCallback onPressed;
  final bool showShop, separator;

  @override
  Widget build(BuildContext context) {
    final items = toFiniteNumber(order['item_count']);
    final status = '${order['status'] ?? ''}'.toUpperCase();
    // The order badge already says "Refunded" / "Refund pending"; add the refund state only when it adds information.
    final cancelled = status == 'REFUND_PENDING' || status == 'REFUNDED';
    final refundStatus = '${order['refund_status'] ?? ''}';
    final refund = refundStatus.isNotEmpty && (!cancelled || refundStatus == 'failed' || refundStatus == 'rejected') ? refundBadge(refundStatus) : null;
    final customer = asString(order['customer_name']) ?? 'Customer';
    final vendor = showShop ? asString(order['vendor_name']) : null;
    final who = [customer, ?vendor].join(' · ');
    final meta = [?vendor, serviceInfo(order['service_type']).label, if (items != null && items != 0) pluralize(items, 'item')].join(' · ');
    final time = formatAdminShort(order['created_at']);
    final ref = orderRef(order['id']);
    final amount = formatMoneyFixed(order['total_price']);
    return OrderRow(
      card: false,
      separator: separator,
      title: customer,
      reference: ref,
      meta: meta,
      serviceType: order['service_type'],
      status: order['status'],
      audience: Audience.admin,
      amount: amount,
      time: refund != null ? [refund.label, if (time.isNotEmpty) time].join(' · ') : time,
      timeTone: refund != null ? textToneOf(refund.tone) : TextTone.textTertiary,
      onPressed: onPressed,
      semanticLabel: 'Order $ref, $amount, ${orderStatusLabel(order['status'], Audience.admin)}${refund != null ? ', ${refund.label}' : ''}, $who',
    );
  }
}

class HeaderFact {
  const HeaderFact(this.label, this.value, {this.mono = false});
  final String label, value;
  final bool mono;
}

/// Key facts of an admin detail page in a two-column grid, on the card that overlaps the page's cobalt hero (the
/// hero carries the name and status). Actions stay in the bottom bar.
class AdminFactsCard extends StatelessWidget {
  const AdminFactsCard({super.key, required this.facts});
  final List<HeaderFact> facts;

  @override
  Widget build(BuildContext context) {
    final shown = facts.where((fact) => fact.value.isNotEmpty).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return PbCard(
      child: LayoutBuilder(
        builder: (context, constraints) => Wrap(
          runSpacing: 12,
          children: [
            for (final fact in shown)
              SizedBox(
                width: constraints.maxWidth / 2,
                child: Semantics(
                  container: true,
                  label: '${fact.label}: ${fact.value}',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      PbText(fact.label, variant: TextVariant.caption, tone: TextTone.textSecondary, maxLines: 1),
                      const SizedBox(height: 2),
                      AnimatedSwitcher(
                        duration: Motion.of(context, const Duration(milliseconds: 200)),
                        child: PbText(fact.value, key: ValueKey(fact.value), variant: fact.mono ? TextVariant.monoStrong : TextVariant.calloutStrong, tabular: true),
                      ),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 17 pt section title above a block that isn't a ListSection (stat grids). Matches the ListSection header.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: Semantics(header: true, child: PbText(title, variant: TextVariant.headline)),
      );
}

/// The segmented control on its card overlapping a brand header (RN `<Card padded={false} style={{ padding: 6 }}>`).
class SegmentCard<T> extends StatelessWidget {
  const SegmentCard({super.key, required this.segments, required this.value, required this.onChanged, this.semanticLabel});
  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => PbCard(
        padded: false,
        child: Padding(padding: const EdgeInsets.all(6), child: SegmentedControl<T>(segments: segments, value: value, onChanged: onChanged, semanticLabel: semanticLabel)),
      );
}

/// "12 shops" under the filter, cross-fading when the count changes.
class ListCount extends StatelessWidget {
  const ListCount(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.press),
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
          child: PbText(text, key: ValueKey(text), variant: TextVariant.footnote, tone: TextTone.textSecondary),
        ),
      );
}

/// The end of a paged list: a small spinner while the next page loads (RN `ListFooterComponent`).
class ListFooter extends StatelessWidget {
  const ListFooter({super.key, required this.loading});
  final bool loading;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: loading ? 32 : 4,
        child: loading ? Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: context.pb.textTertiary))) : null,
      );
}

/// A tappable dense row drawn by hand inside a grouped card (money and coupon rows): pressed fill, the row's own
/// hairline from the text's left edge, and its own accessibility item.
class DenseRow extends StatelessWidget {
  const DenseRow({super.key, required this.child, this.onPressed, this.separator = false, this.semanticLabel, this.semanticHint, this.separatorInset = 16 + 40 + 12});
  final Widget child;
  final VoidCallback? onPressed;
  final bool separator;
  final String? semanticLabel, semanticHint;
  final double separatorInset;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    Widget body(bool pressed) => ColoredBox(
          color: pressed ? p.surfaceSunken : p.surface,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            child,
            if (separator) Container(height: 0.6, margin: EdgeInsets.only(left: separatorInset), color: p.border),
          ]),
        );
    return Pressable(
      semanticLabel: semanticLabel,
      semanticHint: semanticHint,
      excludeChildSemantics: semanticLabel != null,
      onPressed: onPressed == null
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      builder: (context, pressed) => body(pressed && onPressed != null),
    );
  }
}
