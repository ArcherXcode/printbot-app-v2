import '../../core/theme/app_theme.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import '../../features/fees/fees.dart';

const _previewTotal = 100;

/// Upper limits of each rate in the edit form.
const feeLimits = (gst: 28, gateway: 10, fee: 50);

/// Admin → Shop fees (expoPrintbotApp app/(private)/(tabs)/(admin-more)/fees.tsx): the current GST, payment
/// charge and the one processing fee per cycle, each with what a shop receives from a ₹100 order; "Edit" changes them
/// (`PUT /admin/fees`, audit log `fees.update`). New rates apply to orders placed afterwards.
class AdminFeesScreen extends ConsumerWidget {
  const AdminFeesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(adminFeesProvider);
    final fees = query.value;
    void edit() => showEditFeesSheet(context, ref, fees);

    // The page starts with a headed section, so nothing overlaps the hero.
    final hero = BrandHero(
      icon: LucideIcons.percent,
      eyebrow: 'Platform',
      title: 'Shop fees',
      subtitle: 'One processing fee, GST included.',
      overlap: false,
      children: [
        if (fees != null) BrandChipRow(children: [BrandChip(icon: LucideIcons.pencil, label: 'Edit rates', semanticLabel: 'Edit shop fees', onPressed: edit)]),
      ],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6);
    } else if (query.failed || fees == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        icon: LucideIcons.percent,
        title: "Couldn't load the fees.",
        message: query.error != null ? asApiError(query.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminFeesProvider),
      );
    } else {
      final cycles = asJsonList(fees['cycles']);
      body = Column(key: const ValueKey('content'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        StaggeredIn(
          index: 0,
          child: ListSection(
            header: 'Rates',
            footer: "Shop prices include GST. Shops see one processing fee; Razorpay's charge is part of it.",
            children: [
              ListRow(icon: LucideIcons.percent, iconTone: TileTone.neutral, title: 'GST', subtitle: 'Included in shop prices, and charged on both fees', value: formatPercent(fees['gst_percent'])),
              ListRow(
                icon: LucideIcons.credit_card,
                iconTone: TileTone.neutral,
                title: "Razorpay's charge",
                subtitle: 'Of the order total · ${formatPercent(fees['gateway_fee_with_gst_percent'])} with GST, inside the fee',
                value: formatPercent(fees['gateway_fee_percent']),
              ),
            ],
          ),
        ),
        StaggeredIn(
          index: 1,
          child: ListSection(
            header: 'Processing fee by payout cycle',
            footer:
                'The fee is a share of the order total, everything and all GST included. Each row shows what a shop receives from a ${formatMoneyFixed(_previewTotal)} order.',
            children: [
              for (final cycle in cycles)
                Builder(builder: (context) {
                  final example = asJson(cycle['example']);
                  final label = '${cycle['label'] ?? ''}';
                  return ListRow(
                    title: label,
                    subtitle: 'GST included · shop receives ${formatMoneyFixed(example['vendor_earning'])}',
                    value: formatPercent(cycle['fee_percent']),
                    semanticLabel:
                        '$label: ${formatPercent(cycle['fee_percent'])} fee, shop receives ${formatMoneyFixed(example['vendor_earning'])} from ${formatMoneyFixed(example['total'])}',
                  );
                }),
            ],
          ),
        ),
        StaggeredIn(
          index: 2,
          child: ListSection(
            footer: 'Changes apply to orders placed from then on. Orders already placed keep their fees. Every change is recorded in the audit log.',
            children: [ListRow(icon: LucideIcons.percent, iconTone: TileTone.brand, title: 'Change rates', tint: true, onPressed: edit)],
          ),
        ),
      ], 24));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Shop fees',
      brandHeader: hero,
      brandOverlap: false,
      onRefresh: () async {
        ref.invalidate(adminFeesProvider);
        try {
          await ref.read(adminFeesProvider.future);
        } catch (_) {
          // The screen shows the error.
        }
      },
      children: [SmoothSwitcher(child: body)],
    );
  }
}

/// The form's text per field: `gst`, `gateway`, and the fee of each cycle ("1", "7", "15", "30").
Map<String, String> feeDraftFrom(Json? fees) {
  String text(Object? value) => value == null ? '' : (value is num ? jsNumber(value) : '$value');
  final settings = asJson(fees?['settings']);
  final rates = asJson(settings['fee_percent']);
  final cycles = asJsonList(fees?['cycles']);
  Object? cycleRate(int days) => cycles.where((cycle) => toFiniteNumber(cycle['days']) == days).map((cycle) => cycle['fee_percent']).firstOrNull;
  return {
    'gst': text(settings['gst_percent'] ?? fees?['gst_percent']),
    'gateway': text(settings['gateway_fee_percent'] ?? fees?['gateway_fee_percent']),
    for (final days in payoutCycles) '$days': text(rates['$days'] ?? cycleRate(days)),
  };
}

class _FeesModel extends ChangeNotifier {
  _FeesModel(Json? fees)
      : original = feeDraftFrom(fees),
        expected = fees?['settings'] is Map ? asJson(fees!['settings']) : null {
    for (final entry in original.entries) {
      fields[entry.key] = TextEditingController(text: entry.value)..addListener(_changed);
    }
  }

  final Map<String, String> original;

  /// The settings this edit starts from: the server refuses it when someone else changed them meanwhile.
  final Json? expected;
  final fields = <String, TextEditingController>{};
  String? error;
  bool busy = false;
  int shake = 0;

  void _changed() {
    error = null;
    notifyListeners();
  }

  bool _disposed = false;

  /// Changes the state and redraws the sheet; a no-op once the sheet is gone (closed while the request ran).
  void update(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  String text(String key) => fields[key]!.text;
  double? get gst => readPercent(text('gst'), feeLimits.gst);
  double? get gateway => readPercent(text('gateway'), feeLimits.gateway);
  double? fee(int days) => readPercent(text('$days'), feeLimits.fee);
  bool get valid => gst != null && gateway != null && payoutCycles.every((days) => fee(days) != null);
  bool get changed => fields.keys.any((key) => readPercent(text(key), 100) != readPercent(original[key] ?? '', 100));

  @override
  void dispose() {
    _disposed = true;
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }
}

/// Edit every rate with a live ₹100 preview per cycle; saving asks for confirmation.
Future<void> showEditFeesSheet(BuildContext context, WidgetRef ref, Json? fees) async {
  final model = _FeesModel(fees);

  Future<void> save(BuildContext sheetContext) async {
    final gst = model.gst;
    final gateway = model.gateway;
    if (!model.valid || gst == null || gateway == null) {
      model.update(() {
        model.error = "Use numbers like 2 or 2.5: GST up to ${feeLimits.gst}%, Razorpay's charge up to ${feeLimits.gateway}%, fees up to ${feeLimits.fee}%.";
        model.shake++;
      });
      return;
    }
    final least = roundPaise(gateway * (1 + gst / 100));
    if (payoutCycles.any((days) => model.fee(days)! < least)) {
      model.update(() {
        model.error = 'Every fee must be at least ${formatPercent(least)}, what Razorpay charges with GST.';
        model.shake++;
      });
      return;
    }
    final ok = await confirmAction(
      sheetContext,
      title: 'Change shop fees?',
      message: 'The new rates apply to orders placed from now on. Orders already placed keep their fees. Shops see the new rates at sign-up, in the calculator and on Earnings.',
      confirmLabel: 'Change fees',
    );
    if (!ok) return;
    model.update(() => model.busy = true);
    try {
      await adminMutation(ref, (api) => api.updateFees({
            'gateway_fee_percent': gateway,
            'gst_percent': gst,
            'fee_percent': {for (final days in payoutCycles) '$days': model.fee(days) ?? 0},
            'expected': ?model.expected,
          }));
      Toasts.success('Shop fees updated', description: 'They apply to new orders.');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } catch (cause) {
      model.update(() {
        model.busy = false;
        model.error = asApiError(cause).message;
        model.shake++;
      });
    }
  }

  await showPbSheet<void>(
    context,
    title: 'Edit fees',
    builder: (sheetContext) => _EditFeesBody(model: model),
    footer: (sheetContext) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => PbButton(
        label: 'Save new rates',
        size: ButtonSize.lg,
        loading: model.busy,
        fullWidth: true,
        onPressed: model.changed ? () => unawaited(save(sheetContext)) : null,
      ),
    ),
  );
}

class _EditFeesBody extends StatefulWidget {
  const _EditFeesBody({required this.model});
  final _FeesModel model;

  @override
  State<_EditFeesBody> createState() => _EditFeesBodyState();
}

class _EditFeesBodyState extends State<_EditFeesBody> {
  @override
  void dispose() {
    widget.model.dispose();
    super.dispose();
  }

  Widget _field(String key, String label, num max) {
    final model = widget.model;
    final text = model.text(key).trim();
    final bad = text.isNotEmpty && readPercent(text, max) == null;
    return PbTextField(
      label: label,
      controller: model.fields[key]!,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      error: bad ? '0–$max%' : (text.isEmpty ? 'Required' : null),
    );
  }

  Widget _pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final gst = model.gst;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          Shake(
            trigger: model.shake,
            child: Padding(
              padding: context.gutter,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                if (model.error != null) PbBanner(tone: BannerTone.danger, text: model.error!),
                const PbBanner(tone: BannerTone.info, text: 'Changes apply to orders placed from now on. Orders already placed keep their fees.'),
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                  Semantics(header: true, child: const PbText('Rates (%)', variant: TextVariant.headline)),
                  _pair(_field('gateway', "Razorpay's charge", feeLimits.gateway), _field('gst', 'GST', feeLimits.gst)),
                  const PbText("Razorpay's charge is a % of the order total, before GST, and part of the fee below. Only change GST when the tax rate changes.", variant: TextVariant.footnote, tone: TextTone.textTertiary),
                ], 12)),
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                  Semantics(header: true, child: const PbText('Processing fee by payout cycle (%)', variant: TextVariant.headline)),
                  _pair(_field('1', cycleLabel(1), feeLimits.fee), _field('7', cycleLabel(7), feeLimits.fee)),
                  _pair(_field('15', cycleLabel(15), feeLimits.fee), _field('30', cycleLabel(30), feeLimits.fee)),
                  const PbText('A % of the order total, everything and all GST included. Shorter cycles usually cost more.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
                ], 12)),
              ], 16)),
            ),
          ),
          ListSection(header: 'Preview: a ${formatMoneyFixed(_previewTotal)} order', footer: 'What the shop receives on each cycle with these rates.', children: [
            for (final days in payoutCycles)
              Builder(builder: (context) {
                final rate = model.fee(days);
                final preview = gst != null && rate != null ? computeEarnings(_previewTotal, FeeRates(gstPercent: gst, feePercent: rate)) : null;
                return ListRow(
                  title: cycleLabel(days),
                  subtitle: preview != null ? 'Fee ${formatMoneyFixed(preview.processingFee)} · GST inside ${formatMoneyFixed(preview.gstIncluded)}' : 'Check the rates above',
                  value: preview != null ? formatMoneyFixed(preview.vendorEarning) : '—',
                );
              }),
          ]),
        ], 24));
      },
    );
  }
}
