import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/quote.dart';
import '../../features/checkout/rules.dart';
import '../../ui/ui.dart';
import 'checkout/checkout_header.dart';
import 'checkout/extras.dart';
import 'checkout/follow_stock.dart';
import 'checkout/file_options_card.dart';
import 'checkout/price_summary.dart';

/// Step 3 — Options (expoPrintbotApp app/(private)/(checkout)/options.tsx): one card per file with its settings as tags
/// Each file's settings are open from the start with the usual ones picked ("Done" folds them into tags), extras are one
/// closed row that opens into small cards, and there is a live price summary. Sticky "Review order" with the total.
class OptionsScreen extends ConsumerStatefulWidget {
  const OptionsScreen({super.key, this.editExtras = false});

  /// Opened to change the extras: they start open and in view.
  final bool editExtras;

  @override
  ConsumerState<OptionsScreen> createState() => _OptionsScreenState();
}

class _OptionsScreenState extends ConsumerState<OptionsScreen> {
  /// The files whose settings the customer folded away.
  final _folded = <String>{};
  final _extrasKey = GlobalKey();
  late bool _extrasOpen = widget.editExtras;

  @override
  void initState() {
    super.initState();
    if (widget.editExtras) _showExtras();
  }

  void _setExtras(bool open) {
    setState(() => _extrasOpen = open);
    if (open) _showExtras();
  }

  /// Brings the opened items up from below the fold.
  void _showExtras() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _extrasKey.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: 0.3, duration: Motion.of(context, const Duration(milliseconds: 250)), curve: Curves.easeInOut);
      });

  Future<void> _review() async {
    final edit = await context.push<String>('/checkout/review');
    if (mounted && edit == 'extras') _setExtras(true);
  }

  void _applyToAll(CheckoutCatalog catalog, CatalogService service, String sourceKey) {
    final state = ref.read(checkoutProvider);
    final source = state.file(sourceKey);
    if (source == null) return;
    var changed = 0;
    for (final other in state.files) {
      if (other.key == source.key || other.kind != source.kind) continue;
      // Pages and notes stay per file; mixed pages this file doesn't have are left out.
      final merged = fitMixedPages(source.settings, other.uploaded?.pageCount ?? 0).copyWith(pageSelection: other.settings.pageSelection, notes: other.settings.notes);
      ref.read(checkoutProvider.notifier).replaceSettings(other.key, sanitizeSettings(catalog, service, other.kind, merged));
      changed++;
    }
    Toasts.success(changed > 0 ? 'Applied to $changed more ${changed == 1 ? 'file' : 'files'}' : 'Nothing else to update');
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(checkoutProvider);
    final vendor = draft.vendor;
    final serviceType = draft.serviceType;
    if (vendor == null || serviceType == null) {
      return PbScreen(title: 'Print options', children: [
        EmptyState(icon: LucideIcons.store, title: 'No order in progress.', message: 'Pick a print shop to start an order.', actionLabel: 'Find a shop', onAction: () => context.go('/home')),
      ]);
    }

    final catalogAsync = ref.watch(checkoutCatalogProvider(vendor.id));
    final draftQuote = ref.watch(draftQuoteProvider);
    if (catalogAsync.isLoading && !catalogAsync.hasValue) {
      return CheckoutScaffold(shopName: vendor.name, serviceType: serviceType, children: [
        CheckoutStepHeader(step: 3, serviceType: serviceType),
        const SkeletonRows(count: 3, withLeading: true),
      ]);
    }
    final catalog = catalogAsync.value;
    followStock(context, ref, vendor.id, catalog);
    final service = findService(catalog, serviceType);
    if (catalog == null || service == null) {
      return CheckoutScaffold(shopName: vendor.name, serviceType: serviceType, children: [
        CheckoutStepHeader(step: 3, serviceType: serviceType),
        EmptyState(
          tone: TileTone.danger,
          title: "Couldn't load this shop's prices.",
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(checkoutCatalogProvider(vendor.id)),
        ),
      ]);
    }

    final files = draft.files;
    final stationeryOnly = isStationeryService(serviceType);
    final quote = draftQuote.quote;
    final payload = draftQuote.payload;
    final error = draftQuote.error;
    final total = quote != null && payload != null ? formatMoney(quote.total) : null;
    // Uploaded files with a problem of their own (a page range that doesn't exist) say what it is on their card.
    final wrong = files.any((f) => f.status == UploadStatus.uploaded && fileProblem(f) != null);
    final disabledReason = payload == null
        ? (stationeryOnly ? 'Add at least one item to continue.' : (wrong ? 'Choose which pages to print to continue.' : 'Finish uploading your files to continue.'))
        : null;
    final itemCount = stationeryOnly ? quote?.stationeryLines.fold<int>(0, (sum, item) => sum + item.quantity) ?? 0 : files.length;
    final gstLine = quote != null ? gstNote(quote) : null;
    final barHint = error != null
        ? null
        : disabledReason ??
            [stationeryOnly ? pluralize(itemCount, 'item') : pluralize(files.length, serviceType == 'PASSPORT_PHOTOS' ? 'photo' : 'file'), gstLine].whereType<String>().join(' · ');
    final linesByFile = draftQuote.linesByFile;

    return CheckoutScaffold(
      shopName: vendor.name,
      serviceType: serviceType,
      footer: BottomBar(value: total, hint: barHint, children: [
        PbButton(
          label: 'Review order',
          size: ButtonSize.lg,
          fullWidth: true,
          loading: payload != null && quote == null && error == null,
          onPressed: payload == null || (quote == null && error == null) ? null : _review,
        ),
      ]),
      children: withStepHeader(
        CheckoutStepHeader(
          step: 3,
          serviceType: serviceType,
          title: stationeryOnly ? 'Choose items' : 'Print options',
          note: stationeryOnly ? 'Picked up with your order from ${vendor.name}.' : 'The usual settings are picked. Change anything you like.',
        ),
        [
          if (error != null) PbBanner(inset: true, tone: BannerTone.danger, text: error),
          if (stationeryOnly)
            catalog.stationeryItems.isEmpty
                ? const EmptyState(icon: LucideIcons.package, title: "This shop hasn't listed stationery in the app yet.")
                : StationeryList(items: catalog.stationeryItems, layout: StationeryLayout.grid)
          else ...[
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              for (var i = 0; i < files.length; i++)
                StaggeredIn(
                  key: ValueKey(files[i].key),
                  index: i,
                  child: FileOptionsCard(
                    file: files[i],
                    catalog: catalog,
                    service: service,
                    line: files[i].uploaded != null ? linesByFile[files[i].uploaded!.fileId] : null,
                    priceUpdating: draftQuote.isUpdating,
                    expanded: !_folded.contains(files[i].key),
                    onToggle: (next) => setState(() => next ? _folded.remove(files[i].key) : _folded.add(files[i].key)),
                    onChange: (settings) => ref.read(checkoutProvider.notifier).replaceSettings(files[i].key, settings),
                    onApplyToAll: files.where((other) => other.kind == files[i].kind).length > 1 ? () => _applyToAll(catalog, service, files[i].key) : null,
                    onEditPhoto: () => context.push('/checkout/photo?key=${files[i].key}'),
                    onPreviewPages: files[i].uploaded?.fileType == 'pdf' && (files[i].uploaded?.pageCount ?? 0) > 1 ? () => context.push('/checkout/pages?key=${files[i].key}') : null,
                  ),
                ),
            ], 12)),
            ExtrasSection(key: _extrasKey, items: catalog.stationeryItems, open: _extrasOpen, onToggle: _setExtras),
          ],
          if (payload != null && error == null)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Semantics(header: true, child: const PbText('Price so far', variant: TextVariant.calloutStrong))),
              const SizedBox(height: 10),
              PbCard(
                child: SmoothSwitcher(
                  child: quote != null
                      ? PriceSummary(key: const ValueKey('summary'), quote: quote, updating: draftQuote.isUpdating)
                      : PriceSummarySkeleton(key: const ValueKey('skeleton'), rows: files.length.clamp(1, 3)),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: PbText("From ${vendor.name}'s price list. Checked again when you pay.", variant: TextVariant.footnote, tone: TextTone.textTertiary),
              ),
            ]),
        ],
      ),
    );
  }
}
