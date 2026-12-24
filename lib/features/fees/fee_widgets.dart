import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'fees.dart';

/// An amount that cross-fades when it changes (typing a price in the calculator updates every line).
class _Amount extends StatelessWidget {
  const _Amount(this.text, {this.variant = TextVariant.bodyStrong, this.tone = TextTone.text, this.weight});
  final String text;
  final TextVariant variant;
  final TextTone tone;
  final FontWeight? weight;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.of(context, Motion.press),
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
        child: PbText(text, key: ValueKey(text), variant: variant, tone: tone, tabular: true, weight: weight),
      );
}

/// Money breakdown card (expoPrintbotApp components/fees/FeeBreakdown.tsx `FeeBreakdownSection`): each step on its own
/// row, amounts in tabular figures, the result on a sunken footer row (like the checkout total), and an optional
/// [notice] under it ("On hold"). Used by the fee calculator, the shop's order ticket and Earnings, and admin.
/// [format]: `formatPrice` for shops ("₹93.03", "₹100"), `formatMoneyFixed` for admin ("₹100.00"). [flat] is RN's
/// `elevation="flat"` (border, no shadow).
class FeeBreakdownSection extends StatelessWidget {
  const FeeBreakdownSection({super.key, required this.lines, this.header, this.footer, this.notice, this.format = formatPrice, this.flat = false});
  final List<BreakdownLine> lines;
  final String? header;
  final Object? footer;
  final ({String title, String text})? notice;
  final MoneyFormat format;
  final bool flat;

  @override
  Widget build(BuildContext context) => ListSection(header: header, footer: footer, flat: flat, children: [
        for (final line in lines)
          if (line.kind == LineKind.total)
            _TotalRow(line: line, value: signedAmount(line.amount, line.kind, format))
          else
            ListRow(
              title: line.label,
              subtitle: line.hint,
              semanticLabel:
                  '${line.label}${line.kind == LineKind.minus ? ', minus' : (line.kind == LineKind.plus ? ', plus' : '')} ${line.amount == null ? 'not available' : format(line.amount!.abs())}${line.hint != null ? '. ${line.hint}' : ''}',
              trailing: _Amount(
                signedAmount(line.amount, line.kind, format),
                variant: line.kind == LineKind.info ? TextVariant.body : TextVariant.bodyStrong,
                tone: line.kind == LineKind.info ? TextTone.textTertiary : TextTone.text,
              ),
            ),
        if (notice != null) ListRow(icon: LucideIcons.triangle_exclamation_point, iconTone: TileTone.warning, title: notice!.title, subtitle: notice!.text),
      ]);
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.line, required this.value});
  final BreakdownLine line;
  final String value;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: '${line.label}: $value',
        excludeSemantics: true,
        child: Container(
          color: context.pb.surfaceSunken,
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  PbText(line.label, variant: TextVariant.headline),
                  if (line.hint != null) PbText(line.hint!, variant: TextVariant.footnote, tone: TextTone.textSecondary),
                ]),
              ),
              const SizedBox(width: 12),
              // The total keeps its line; only at the largest text sizes in a narrow column does it shrink to fit (at
              // most 60 % of the row) rather than overflow.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _Amount(value, variant: TextVariant.title3, weight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      );
}

/// Fee explainer and price calculator for shops (expoPrintbotApp components/fees/FeeCalculatorSheet.tsx): type a price
/// (GST included), pick a payout cycle, and see GST inside → payment processing → payout amount → commission → GST on
/// commission → "You receive". Rates come from `GET /fees`; the maths matches the API to the paisa. Each opening starts
/// from the shop's own [cycle]. Opened from sign-up, Account, Earnings and the shop's prices.
Future<void> showFeeCalculatorSheet(BuildContext context, {int? cycle}) => showPbSheet<void>(
      context,
      title: 'What you receive',
      cancelLabel: 'Close',
      action: (sheetContext) => SheetAction(label: 'Done', onPressed: () => Navigator.of(sheetContext).pop()),
      builder: (_) => _FeeCalculator(initialCycle: cycle ?? defaultPayoutCycle),
    );

class _FeeCalculator extends ConsumerStatefulWidget {
  const _FeeCalculator({required this.initialCycle});
  final int initialCycle;

  @override
  ConsumerState<_FeeCalculator> createState() => _FeeCalculatorState();
}

class _FeeCalculatorState extends ConsumerState<_FeeCalculator> {
  final _price = TextEditingController(text: '100');
  late int _cycle = widget.initialCycle;

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feesQuery = ref.watch(feesProvider);
    final fees = feesQuery.value;
    final price = parseRupees(_price.text);
    final rates = cycleRates(fees, _cycle);
    final earnings = rates != null && price != null ? computeEarnings(price, rates) : null;
    final priceError = _price.text.trim().isNotEmpty && price == null ? 'Enter a price like 2, 12.50 or 450.' : null;

    final Widget result;
    if (feesQuery.isLoading && fees == null) {
      result = const SkeletonRows(key: ValueKey('loading'), count: 5);
    } else if (fees == null) {
      result = PbBanner(
        key: const ValueKey('error'),
        inset: true,
        tone: BannerTone.danger,
        text: "Couldn't load the current rates. Check your connection.",
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(feesProvider),
      );
    } else if (earnings != null && rates != null) {
      result = Column(key: const ValueKey('breakdown'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        FeeBreakdownSection(
          header: 'From a ${formatMoney(earnings.total)} order',
          lines: earningsLines(
            EarningsFigures.fromEarnings(earnings),
            BreakdownRates(gstPercent: fees.gstPercent, gatewayFeePercent: fees.gatewayFeePercent, commissionPercent: rates.commissionPercent, cycle: _cycle),
          ),
          footer: 'Rates can change. Every order keeps the rates from when it was placed.',
        ),
        ListSection(
          header: 'Same price, other payout cycles',
          footer: 'Shorter payout cycles cost more. Change yours any time in Settings → Payout cycle.',
          children: [
            for (final entry in fees.cycles)
              Builder(builder: (context) {
                final other = computeEarnings(earnings.total, FeeRates(gstPercent: fees.gstPercent, gatewayFeePercent: fees.gatewayFeePercent, commissionPercent: entry.commissionPercent));
                return ListRow(
                  title: entry.label,
                  subtitle: '${formatPercent(entry.commissionPercent)} commission + GST',
                  value: formatMoney(other.vendorEarning),
                  selected: entry.days == _cycle,
                  onPressed: () => setState(() => _cycle = entry.days),
                  semanticLabel: '${entry.label}: you receive ${formatMoney(other.vendorEarning)}',
                );
              }),
          ],
        ),
      ], 24));
    } else {
      result = const PbBanner(key: ValueKey('empty'), inset: true, tone: BannerTone.info, text: 'Enter a price to see the breakdown.');
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      Padding(
        padding: context.gutter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          PbText(
            'Your prices include GST${fees != null ? ' (${formatPercent(fees.gstPercent)})' : ''} and customers pay exactly that. Type a price to see what reaches your bank.',
            variant: TextVariant.callout,
            tone: TextTone.textSecondary,
          ),
          PbTextField(
            label: 'Price, including GST',
            icon: LucideIcons.indian_rupee,
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            placeholder: '100',
            error: priceError,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const PbText('Payout cycle', variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
            const SizedBox(height: 8),
            SegmentedControl<int>(
              semanticLabel: 'Payout cycle',
              segments: [for (final days in payoutCycles) Segment(days, cycleShortLabel(days), semanticLabel: cycleLabel(days))],
              value: _cycle,
              onChanged: (next) => setState(() => _cycle = next),
            ),
          ]),
        ], 16)),
      ),
      SmoothSwitcher(child: result),
    ], 24));
  }
}

/// The four payout cycles as a choice list: name, commission and what a ₹100 order pays the shop on that cycle (rates
/// from `GET /fees`). expoPrintbotApp components/fees/PayoutCycles.tsx `PayoutCycleOptions`: shop sign-up and the
/// payout-cycle sheet. [inset] false is RN's `variant="plain"` (no side gutter).
class PayoutCycleOptions extends ConsumerWidget {
  const PayoutCycleOptions({super.key, required this.value, required this.onChanged, this.header, this.footer, this.inset = true});
  final int value;
  final ValueChanged<int> onChanged;
  final String? header;
  final Object? footer;
  final bool inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feesQuery = ref.watch(feesProvider);
    final fees = feesQuery.value;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      ListSection(
        header: header,
        footer: footer,
        inset: inset,
        children: [
          for (final cycle in payoutCycles)
            ListRow(
              title: cycleLabel(cycle),
              subtitle: cycleSummary(fees, cycle) ?? (feesQuery.isLoading ? 'Loading rates…' : null),
              selected: value == cycle,
              onPressed: () => onChanged(cycle),
              semanticLabel: [cycleLabel(cycle), ?cycleSummary(fees, cycle)].join(', '),
            ),
        ],
      ),
      if (feesQuery.hasError && !feesQuery.hasValue) ...[
        const SizedBox(height: 12),
        PbBanner(
          tone: BannerTone.warning,
          text: "Couldn't load the current rates. You can still choose; every rate is shown before your first order.",
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(feesProvider),
          inset: inset,
        ),
      ],
    ]);
  }
}

class _PayoutCycleForm extends SheetForm {
  _PayoutCycleForm(this.current) : choice = current;
  final int current;
  int choice;
}

/// Account → Payout cycle (expoPrintbotApp components/fees/PayoutCycles.tsx `PayoutCycleSheet`): how often the shop is
/// paid. [save] sends the change (`PUT /vendor { settlement_period }`) and throws an [ApiError] to show its message; a
/// change applies to orders placed afterwards, and every placed order keeps its rate.
Future<void> showPayoutCycleSheet(BuildContext context, {required int current, required Future<void> Function(int cycle) save}) {
  final form = _PayoutCycleForm(current);
  Future<void> submit(BuildContext sheetContext) async {
    if (form.choice == form.current) {
      Navigator.of(sheetContext).pop();
      return;
    }
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      await save(form.choice);
      Toasts.success('${cycleLabel(form.choice)} payouts', description: 'Applies to orders placed from now on.');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } catch (error) {
      form.fail(asApiError(error).message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'Payout cycle',
    listenable: form,
    builder: (context) => Consumer(builder: (context, ref, _) {
      final commission = ref.watch(feesProvider).value?.cycle(form.choice)?.commissionPercent;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Padding(
          padding: context.gutter,
          child: Shake(
            trigger: form.shake == 0 ? null : form.shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
              PbText(
                'We pay you ${cycleSentence(form.choice)} for the orders collected in that time${commission != null ? ', with a ${formatPercent(commission)} commission (+ GST)' : ''}. Shorter cycles cost more.',
                variant: TextVariant.callout,
                tone: TextTone.textSecondary,
              ),
            ], 12)),
          ),
        ),
        PayoutCycleOptions(
          value: form.choice,
          onChanged: (cycle) => form.update(() => form.choice = cycle),
          footer: 'A change applies to orders placed after you save it. Orders already placed keep the rate they were placed at.',
        ),
      ], 24));
    }),
    footer: (context) => PbButton(
      size: ButtonSize.lg,
      label: form.choice == form.current ? 'Done' : 'Switch to ${cycleLabel(form.choice).toLowerCase()} payouts',
      loading: form.saving,
      fullWidth: true,
      onPressed: () => submit(context),
    ),
  ).whenComplete(form.disposeLater);
}
