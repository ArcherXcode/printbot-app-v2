import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/pricing.dart';
import 'logic/stationery.dart';
import 'logic/vendor_format.dart';
import 'prices/add_price_item_sheet.dart';
import 'prices/price_group_section.dart';
import 'prices/services_section.dart';

/// Account → Prices and services (expoPrintbotApp app/(private)/(more)/prices.tsx, added 18 December): a cobalt hero
/// ("What you receive" opens the fee calculator) → services on/off (each switch saves at once) → stationery → the price
/// list, group by group, with ₹ fields. Price edits are a draft: a bottom bar saves or discards them, and leaving with
/// unsaved edits asks first (Back and Android's Back). Same rules as the web dashboard's Prices page. Prices include GST.
class PricesScreen extends ConsumerStatefulWidget {
  const PricesScreen({super.key});

  @override
  ConsumerState<PricesScreen> createState() => _PricesScreenState();
}

class _PricesScreenState extends ConsumerState<PricesScreen> {
  final _drafts = <String, List<DraftItem>>{};
  var _errors = <String, String>{};
  bool _saving = false;
  String? _saveError;

  // The saved items per group, made once per load of the price list (their uids key the rows and errors).
  List<Json>? _savedFrom;
  Map<String, List<DraftItem>> _saved = const {};

  Map<String, List<DraftItem>> _savedFor(List<Json> groups, List<Json>? source) {
    if (!identical(source, _savedFrom)) {
      _savedFrom = source;
      _saved = {for (final group in groups) '${group['group']}': [for (final item in asJsonList(group['items'])) toDraft(group, item)]};
    }
    return _saved;
  }

  List<DraftItem> _itemsFor(String groupKey) => _drafts[groupKey] ?? _saved[groupKey] ?? const [];

  void _updateGroup(String groupKey, List<DraftItem> Function(List<DraftItem> items) updater) => setState(() {
        _drafts[groupKey] = updater(_drafts[groupKey] ?? _saved[groupKey] ?? const []);
        _saveError = null;
      });

  void _clearError(String key) {
    if (!_errors.containsKey(key)) return;
    setState(() => _errors = {..._errors}..remove(key));
  }

  Future<void> _askRemove(Json group, DraftItem item) async {
    if (!item.isNew) {
      final ok = await confirmAction(
        context,
        title: 'Remove ${item.label.isNotEmpty ? item.label : item.key}?',
        message: "It's removed when you save your prices. Customers can't choose it any more.",
        confirmLabel: 'Remove',
        destructive: true,
      );
      if (!ok) return;
    }
    _updateGroup('${group['group']}', (items) => items.where((entry) => entry.uid != item.uid).toList());
  }

  Future<void> _askDiscard() async {
    final ok = await confirmAction(context, title: 'Discard your changes?', message: 'Your prices go back to what customers see now.', confirmLabel: 'Discard', cancelLabel: 'Keep editing', destructive: true);
    if (!ok || !mounted) return;
    setState(() {
      _drafts.clear();
      _errors = {};
      _saveError = null;
    });
  }

  Future<void> _askLeave() async {
    final ok = await confirmAction(
      context,
      title: 'Leave without saving?',
      message: "Your price changes aren't saved yet. Customers keep seeing the old prices.",
      confirmLabel: 'Leave without saving',
      cancelLabel: 'Keep editing',
      destructive: true,
    );
    // `pop` (not `maybePop`) skips the PopScope that asked.
    if (ok && mounted) Navigator.of(context).pop();
  }

  Future<void> _save(List<Json> dirtyGroups) async {
    final allErrors = <String, String>{};
    final work = [
      for (final group in dirtyGroups)
        () {
          final result = validateGroup(group, _itemsFor('${group['group']}'));
          allErrors.addAll(result.errors);
          return (group: group, payload: result.payload);
        }(),
    ];
    // Either price can make the pair wrong, so both are checked when one of them changed.
    if (dirtyGroups.any((group) => group['group'] == doubleSidedGroup || group['group'] == 'paper_size')) {
      doubleSidedErrors(_itemsFor(doubleSidedGroup), _itemsFor('paper_size')).forEach((key, message) => allErrors.putIfAbsent(key, () => message));
    }
    setState(() => _errors = allErrors);
    if (allErrors.isNotEmpty) {
      Toasts.error('Check the prices in red', description: 'Fix them, then save again.');
      return;
    }

    final api = ref.read(vendorApiProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final done = <String>[];
    try {
      for (final entry in work) {
        final key = '${entry.group['group']}';
        try {
          await api.updateGroup(key, entry.payload);
          done.add(key);
        } catch (error) {
          final message = asApiError(error).message;
          final title = groupCopy(entry.group).title;
          if (mounted) setState(() => _saveError = "$title wasn't saved: $message");
          Toasts.error("Couldn't save ${title.toLowerCase()}", description: message);
          break;
        }
      }
      if (done.length == work.length) Toasts.success('Prices saved', description: 'Customers see the new prices on their next order.');
    } finally {
      if (done.isNotEmpty) {
        container.invalidate(shopHasPricesProvider);
        // Keep the drafts on screen until the saved prices are back (no flash of the old ones).
        await container.refresh(serviceTemplatesProvider.future).then<void>((_) {}, onError: (_) {});
        if (mounted) {
          setState(() {
            for (final key in done) {
              _drafts.remove(key);
            }
          });
        }
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final templatesQuery = ref.watch(serviceTemplatesProvider);
    final builtIns = builtInKeys(ref.watch(builtInTemplatesProvider).value);
    final vendor = ref.watch(sessionProvider.select((s) => s.vendor));
    final cycle = toPayoutCycle(vendor['settlement_period']);
    final rates = cycleRates(ref.watch(feesProvider).value, cycle);
    final stationery = ref.watch(myStationeryProvider);
    final services = ref.watch(myServicesProvider).value;

    final source = templatesQuery.value;
    final groups = (source ?? const <Json>[]).where((group) => !'${group['group']}'.toLowerCase().contains('stationery')).toList();
    final saved = _savedFor(groups, source);
    final dirtyGroups = groups.where((group) => isDraftDirty(group, saved['${group['group']}'] ?? const [], _drafts['${group['group']}'])).toList();
    final dirty = dirtyGroups.isNotEmpty;

    final stationeryRows = (stationery.value ?? const <Json>[]).map(StationeryRow.fromJson).toList();
    final shownItems = stationeryRows.where((item) => item.active).length;
    final names = [for (final group in dirtyGroups) groupCopy(group).title.toLowerCase()];

    final footer = dirty
        ? BottomBar(
            key: const ValueKey('unsaved'),
            hint: _saveError ?? 'Unsaved changes in ${names.length <= 2 ? names.join(' and ') : pluralize(names.length, 'price group')}.',
            children: [
              PbButton(variant: ButtonVariant.secondary, size: ButtonSize.lg, label: 'Discard', fullWidth: true, onPressed: _saving ? null : _askDiscard),
              PbButton(size: ButtonSize.lg, label: 'Save prices', fullWidth: true, loading: _saving, onPressed: () => _save(dirtyGroups)),
            ],
          )
        : null;

    final Widget priceList;
    if (templatesQuery.isLoading && source == null) {
      priceList = const SkeletonRows(key: ValueKey('loading'), count: 5);
    } else if (templatesQuery.hasError && source == null) {
      priceList = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Your prices didn't load.",
        message: asApiError(templatesQuery.error!).message,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(serviceTemplatesProvider),
      );
    } else if (groups.isEmpty) {
      priceList = EmptyState(
        key: const ValueKey('empty'),
        icon: LucideIcons.tags,
        title: "Your price list isn't ready yet.",
        message: 'Try again in a moment.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(serviceTemplatesProvider),
      );
    } else {
      priceList = Column(key: const ValueKey('groups'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (index, child) in spaced([
          for (final group in groups)
            () {
              final key = '${group['group']}';
              final items = _itemsFor(key);
              return PriceGroupSection(
                key: ValueKey(key),
                group: group,
                items: items,
                saved: saved[key] ?? const [],
                errors: _errors,
                disabled: _saving,
                preview: key == doubleSidedGroup
                    ? doubleSidedPreview(items, _itemsFor('paper_size'))
                    : asBool(asJson(group['config'])['has_color_split']) == true
                    ? paperSizePreview(items, rates != null ? (price) => computeEarnings(price, rates).vendorEarning : null)
                    : null,
                isRemovable: (item) => item.isNew || (builtIns != null && !(builtIns[key]?.contains(item.key) ?? false)),
                onChangePrice: (uid, field, value) {
                  _clearError('$uid:${field.api}');
                  _updateGroup(key, (list) => [for (final item in list) item.uid == uid ? item.withPrice(field, value) : item]);
                },
                onAdd: () async {
                  final added = await showAddPriceItem(
                    context,
                    group: group,
                    takenKeys: [for (final item in _itemsFor(key)) item.isNew ? optionKeyFromLabel(item.label) : item.key],
                  );
                  if (added != null && mounted) _updateGroup(key, (list) => [...list, added]);
                },
                onRemove: (item) => _askRemove(group, item),
              );
            }(),
        ], 24).indexed)
          index.isEven ? StaggeredIn(index: index ~/ 2, child: child) : child,
      ]);
    }

    return PopScope(
      // Don't lose edits to Back or Android's Back: ask first (the web's "Leave without saving?").
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askLeave();
      },
      child: PbScreen(
        navBar: NavBarStyle.brand,
        title: 'Prices and services',
        // The first item is a section title, not a card: it must not ride up onto the cobalt header (3:1 contrast).
        brandOverlap: false,
        // Refreshing keeps unsaved drafts (they're separate state).
        onRefresh: () => Future.wait([
          ref.refresh(serviceTemplatesProvider.future).then<void>((_) {}, onError: (_) {}),
          ref.refresh(myStationeryProvider.future).then<void>((_) {}, onError: (_) {}),
        ]),
        brandHeader: BrandHero(
          overlap: false,
          icon: LucideIcons.tags,
          eyebrow: 'Your shop',
          title: 'Prices and services',
          subtitle: 'What you offer. Prices include GST.',
          children: [
            BrandChipRow(children: [
              BrandChip(
                icon: LucideIcons.calculator,
                label: 'What you receive',
                semanticHint: 'Shows the fees and what reaches your bank for a price',
                onPressed: () => showFeeCalculatorSheet(context, cycle: cycle),
              ),
            ]),
          ],
        ),
        footer: AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 220)),
          switchInCurve: Motion.ease,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => SizeReveal(sizeFactor: animation, child: child),
          child: footer ?? const SizedBox(key: ValueKey('saved'), width: double.infinity),
        ),
        children: [
          ServicesSection(showLegal: vendor['status'] == 'approved'),
          ListSection(children: [
            ListRow(
              icon: LucideIcons.package,
              iconTone: TileTone.stationery,
              title: 'Stationery items',
              subtitle: isServiceOn(services, 'STATIONERY_ITEMS') ? 'Files, pens and notebooks customers can add to an order' : 'Turn on Stationery above so customers can see them',
              value: stationery.value != null ? (stationeryRows.isEmpty ? 'None yet' : '$shownItems shown') : null,
              onPressed: () => context.push('/stationery'),
            ),
          ]),
          SmoothSwitcher(child: priceList),
        ],
      ),
    );
  }
}
