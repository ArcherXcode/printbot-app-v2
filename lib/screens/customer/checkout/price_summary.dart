import 'package:flutter/material.dart';

import '../../../core/format.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/order_items.dart' show sheetsText;
import '../../../data/models.dart';
import '../../../features/checkout/quote.dart';
import '../../../ui/ui.dart';
import 'common.dart';

/// expoPrintbotApp components/checkout/PriceSummary.tsx.

/// A figure that eases to its new value (cross-fade) and dims while a newer quote loads.
class Amount extends StatelessWidget {
  const Amount(this.text, {super.key, this.variant = TextVariant.subhead, this.tone = TextTone.text, this.dim = false, this.weight});
  final String text;
  final TextVariant variant;
  final TextTone tone;
  final bool dim;
  final FontWeight? weight;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        opacity: dim ? 0.45 : 1,
        duration: Motion.of(context, Motion.press),
        child: AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 180)),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(animation), child: child),
          ),
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
          child: PbText(text, key: ValueKey(text), variant: variant, tone: tone, tabular: true, weight: weight),
        ),
      );
}

/// One money row: label (and a quieter line under it) on the left, the amount on the right. `saving` is green.
class MoneyRow extends StatelessWidget {
  const MoneyRow({super.key, required this.label, required this.amount, this.detail, this.dim = false, this.strong = false, this.saving = false, this.semanticLabel});
  final String label, amount;
  final String? detail, semanticLabel;
  final bool dim, strong, saving;

  @override
  Widget build(BuildContext context) {
    final variant = strong ? TextVariant.subheadStrong : TextVariant.subhead;
    final tone = saving ? TextTone.successText : TextTone.text;
    return Semantics(
      container: true,
      label: semanticLabel ?? [label, detail, amount].whereType<String>().join(', '),
      excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PbText(label, variant: variant, tone: tone, maxLines: 2),
            if (detail != null) ...[const SizedBox(height: 2), PbText(detail!, variant: TextVariant.caption, tone: TextTone.textSecondary, tabular: true, maxLines: 2)],
          ]),
        ),
        const SizedBox(width: 12),
        Amount(amount, variant: variant, tone: tone, dim: dim),
      ]),
    );
  }
}

/// "Subtotal ₹120" and "Offer WELCOME50 −₹50" above the total, when a coupon takes something off.
class DiscountRows extends StatelessWidget {
  const DiscountRows({super.key, required this.quote, this.dim = false});
  final Quote quote;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final coupon = quote.coupon;
    if (coupon == null || quote.discount <= 0) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MoneyRow(label: 'Subtotal', amount: formatMoney(quote.subtotal ?? quote.total + quote.discount), dim: dim),
      const SizedBox(height: 12),
      MoneyRow(
        label: 'Offer ${coupon.code}',
        amount: '−${formatMoney(quote.discount)}',
        semanticLabel: 'Offer ${coupon.code}, minus ${formatMoney(quote.discount)}',
        dim: dim,
        saving: true,
      ),
    ]);
  }
}

/// "Total ₹131 · Includes ₹6 GST": the end of every price summary.
class TotalRow extends StatelessWidget {
  const TotalRow({super.key, required this.quote, this.dim = false});
  final Quote quote;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final gst = gstNote(quote);
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Total ${formatMoney(quote.total)}${gst != null ? ', ${gst.toLowerCase()}' : ''}',
      excludeSemantics: true,
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const PbText('Total', variant: TextVariant.headline),
            if (gst != null) ...[
              const SizedBox(height: 2),
              AnimatedOpacity(
                opacity: dim ? 0.45 : 1,
                duration: Motion.of(context, Motion.press),
                child: PbText(gst, variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
              ),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        Amount(formatMoney(quote.total), variant: TextVariant.title2, dim: dim, weight: FontWeight.w700),
      ]),
    );
  }
}

/// Live price summary (§5): one row per file (or, [detailed], every server breakdown line), extras, the subtotal and the
/// offer when a coupon applies, then the total with the GST inside it. Dims while a new quote loads so the old figure
/// never reads as final.
class PriceSummary extends StatelessWidget {
  const PriceSummary({super.key, required this.quote, this.updating = false, this.detailed = false});
  final Quote quote;
  final bool updating, detailed;

  @override
  Widget build(BuildContext context) {
    final many = quote.lines.length > 1;
    final rows = <Widget>[
      if (detailed)
        for (final line in quote.breakdownLines)
          MoneyRow(
            label: plainLabel(line.entry.label),
            detail: '${many ? '${line.fileName} · ' : ''}${formatMoney(line.entry.unitPrice)} × ${line.entry.quantity}',
            amount: formatMoney(line.entry.total),
            dim: updating,
          )
      else
        for (final line in quote.lines)
          MoneyRow(
            label: line.name,
            detail: sheetsText(line.copies, line.settings) ?? [if (line.pages > 0) pluralize(line.pages, 'page'), pluralize(line.copies, 'copy', 'copies')].join(' × '),
            amount: formatMoney(line.amount),
            dim: updating,
          ),
      for (final item in quote.stationeryLines)
        MoneyRow(label: '${item.name} × ${item.quantity}', detail: '${formatMoney(item.unitPrice)} each', amount: formatMoney(item.total), dim: updating),
      const Hairline(),
      if (quote.coupon != null && quote.discount > 0) ...[DiscountRows(quote: quote, dim: updating), const Hairline()],
      TotalRow(quote: quote, dim: updating),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(rows, 12));
  }
}

/// Placeholder with the summary's shape while the first quote loads.
class PriceSummarySkeleton extends StatelessWidget {
  const PriceSummarySkeleton({super.key, this.rows = 2});
  final int rows;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading the price',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          for (var i = 0; i < rows; i++)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Skeleton(widthFactor: i.isOdd ? 0.45 : 0.6, height: 13, radius: 6),
                  const SizedBox(height: 6),
                  const Skeleton(widthFactor: 0.3, height: 10, radius: 5),
                ]),
              ),
              const SizedBox(width: 12),
              const Skeleton(width: 44, height: 13, radius: 6),
            ]),
          const Hairline(),
          const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Skeleton(width: 64, height: 16, radius: 8), Skeleton(width: 80, height: 24, radius: 8)]),
        ], 12)),
      );
}
