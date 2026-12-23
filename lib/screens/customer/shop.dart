import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/discovery/discovery_data.dart';
import '../../features/discovery/shops.dart';
import '../../features/offline/offline.dart';
import '../../ui/ui.dart';
import 'checkout/checkout_header.dart' show CheckoutScaffold, CheckoutStepHeader;
import 'checkout/begin_order.dart';
import 'discovery/home_widgets.dart' show PullUpBox;
import 'discovery/shop_widgets.dart';

/// Step 1 — Shop (expoPrintbotApp app/(private)/(checkout)/vendor/[vendorId].tsx): the nav bar names the shop, the step
/// tracker shows step 1 of 4, then a summary card (avatar, name, address, open pill and hours, rating / distance / ready
/// time / queue, Call / Directions), its offers, and the shop's services as tiles in their service colours with the
/// shop's starting price. `?service=` (optional) is the service the customer tapped on Home first; its tile gets the
/// selection ring. `?lat=&lng=` measure the distance from the customer's position.
class ShopScreen extends ConsumerStatefulWidget {
  const ShopScreen({super.key, required this.vendorId});
  final String vendorId;

  @override
  ConsumerState<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends ConsumerState<ShopScreen> {
  Timer? _closedPoll;
  late final AppLifecycleListener _lifecycle;
  DateTime _loadedAt = DateTime.now();
  ShopDetailArgs? _args;
  String? _preselected;

  @override
  void initState() {
    super.initState();
    // Shops open, close and get busy: refresh them when they're out of date and the app comes back.
    _lifecycle = AppLifecycleListener(onResume: () {
      if (DateTime.now().difference(_loadedAt) > ShopListController.staleAfter) _refetch();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_args != null) return;
    Map<String, String> params = const {};
    try {
      params = GoRouterState.of(context).uri.queryParameters;
    } catch (_) {
      // Opened without the router's state (tests): no position, no preselected service.
    }
    final lat = double.tryParse(params['lat'] ?? ''), lng = double.tryParse(params['lng'] ?? '');
    _args = ShopDetailArgs(widget.vendorId, lat: lat != null && lng != null && lat.isFinite && lng.isFinite ? lat : null, lng: lat != null && lng != null && lat.isFinite && lng.isFinite ? lng : null);
    _preselected = params['service'];
  }

  @override
  void dispose() {
    _closedPoll?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refetch() async {
    _loadedAt = DateTime.now();
    await Future.wait([
      ref.refresh(shopDetailProvider(_args!).future).then<void>((_) {}, onError: (_) {}),
      ref.refresh(shopCatalogProvider(widget.vendorId).future).then<void>((_) {}, onError: (_) {}),
      ref.refresh(shopOffersProvider(widget.vendorId).future).then<void>((_) {}, onError: (_) {}),
    ]);
  }

  /// A closed shop is asked again every 30 s, so the page notices when it opens.
  void _pollWhileClosed(bool closed) {
    if (!mounted) return;
    if (closed && _closedPoll == null) {
      _closedPoll = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(shopDetailProvider(_args!)));
    } else if (!closed && _closedPoll != null) {
      _closedPoll!.cancel();
      _closedPoll = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final args = _args!;
    final vendorQuery = ref.watch(shopDetailProvider(args));
    final catalogQuery = ref.watch(shopCatalogProvider(widget.vendorId));
    final offers = ref.watch(shopOffersProvider(widget.vendorId)).value ?? const <ShopOffer>[];
    final draft = ref.watch(checkoutProvider);

    final vendor = vendorQuery.value;
    final catalog = catalogQuery.value;
    final legalName = vendor == null ? null : '${vendor.json['business_legal_name'] ?? ''}'.trim();
    final name = legalName != null && legalName.isNotEmpty ? legalName : (draft.vendor?.name ?? 'Print shop');
    final loading = (vendorQuery.isLoading && !vendorQuery.hasValue) || (catalogQuery.isLoading && !catalogQuery.hasValue);
    final failed = (vendorQuery.hasError && !vendorQuery.isLoading) || (catalogQuery.hasError && !catalogQuery.isLoading) || (!loading && vendor == null);

    Widget content;
    if (loading) {
      content = const KeyedSubtree(key: ValueKey('loading'), child: ShopSummarySkeleton());
    } else if (failed || vendor == null || catalog == null) {
      content = KeyedSubtree(
        key: const ValueKey('failed'),
        child: EmptyState(
          icon: LucideIcons.store,
          tone: TileTone.danger,
          title: "Couldn't open this shop.",
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: () {
            ref.invalidate(shopDetailProvider(args));
            ref.invalidate(shopCatalogProvider(widget.vendorId));
          },
        ),
      );
    } else {
      content = KeyedSubtree(key: const ValueKey('shop'), child: _ShopBody(vendor: vendor, name: name, catalog: catalog, offers: offers, preselected: _preselected, onPoll: _pollWhileClosed));
    }

    return CheckoutScaffold(
      shopName: loading ? 'Print shop' : name,
      serviceType: null,
      navSubtitle: 'Choose what to print',
      onRefresh: () async {
        Haptics.select();
        await _refetch();
      },
      children: [
        const CheckoutStepHeader(step: 1, serviceType: null),
        offlineNotice(ref, [shopSlot(widget.vendorId), shopCatalogSlot(widget.vendorId)], note: 'Placing an order needs the internet.'),
        SmoothSwitcher(child: content),
      ],
    );
  }
}

class _ShopBody extends ConsumerWidget {
  const _ShopBody({required this.vendor, required this.name, required this.catalog, required this.offers, required this.preselected, required this.onPoll});
  final Vendor vendor;
  final String name;
  final ShopCatalog catalog;
  final List<ShopOffer> offers;
  final String? preselected;
  final ValueChanged<bool> onPoll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.pb;
    final v = vendor.json;
    final draft = ref.watch(checkoutProvider);
    final open = vendorOpenState(v['is_open'], v['is_open_now']);
    final isOpen = open.tone == OpenTone.open;
    WidgetsBinding.instance.addPostFrameCallback((_) => onPoll(!isOpen));
    final opening = formatShopTime(asString(v['opening_time']));
    final rating = toFiniteNumber(v['rating']);
    final ratingCount = toFiniteNumber(v['rating_count'])?.round() ?? 0;
    final distance = formatDistance(v['distance_km'], v['distance_meters']);
    final eta = formatTurnaround(v['estimated_wait_minutes']);
    final queue = toFiniteNumber(v['queue_length'])?.round();

    final services = [...catalog.services]..sort((a, b) => _order(a).compareTo(_order(b)));
    final missingType = preselected != null && services.isNotEmpty && !services.any((s) => s.json['service_type'] == preselected) ? preselected : null;
    final missing = missingType != null ? serviceInfo(missingType).label : null;

    final address = joinAddress([v['address_line_1'], v['address_line_2'], v['city']]);
    final hours = formatShopHours(asString(v['opening_time']), asString(v['closing_time']));
    final statusPill = isOpen ? 'Open' : (opening != null ? 'Closed' : open.label);
    // Closed all the same with all-day hours: the shop paused orders, so there's no opening time to give.
    final hoursLine = isOpen ? hours : (opening != null && hours != 'All day' ? 'Opens ${opening.toLowerCase()}' : null);
    final rated = ratingCount > 0 && rating != null;
    final ready = eta != null && isOpen ? '~$eta' : null;

    final facts = [
      rated
          ? ShopFact(key: 'rating', value: rating.toStringAsFixed(1), label: ratingCount == 1 ? '1 rating' : '$ratingCount ratings', star: true)
          : const ShopFact(key: 'rating', value: 'New', label: 'No ratings yet'),
      if (distance != null) ShopFact(key: 'distance', value: distance, label: 'away'),
      if (ready != null) ShopFact(key: 'ready', value: ready, label: 'to be ready'),
      if (queue != null && isOpen) ShopFact(key: 'queue', value: '$queue', label: queue == 1 ? 'order ahead' : 'orders ahead'),
    ];
    final factsLabel = [
      rated ? 'Rated ${rating.toStringAsFixed(1)} from $ratingCount ratings' : 'New shop, no ratings yet',
      if (distance != null) '$distance away',
      if (ready != null) 'Ready in about $eta',
      if (queue != null && isOpen) '$queue ${queue == 1 ? 'order' : 'orders'} ahead',
    ].join(', ');

    final phone = asString(v['phone_contact']);
    final callShop = phone != null && phone.isNotEmpty
        ? () async {
            final ok = await callPhone(phone);
            if (!ok && context.mounted) await notify(context, "Can't place a call", "This shop hasn't shared a phone number.");
          }
        : null;
    final directions = toFiniteNumber(v['latitude']) != null
        ? () async {
            final ok = await openDirections(v['latitude'], v['longitude'], name);
            if (!ok && context.mounted) await notify(context, 'Directions unavailable', "This shop hasn't shared its map location.");
          }
        : null;

    Future<void> choose(CatalogService service) async {
      Haptics.tap();
      await beginOrder(context, ref, vendor: DraftVendor(id: vendor.id, name: name), serviceType: '${service.json['service_type']}');
    }

    final draftFiles = draft.files.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        FadeSlideIn(
          child: ShopSummary(
            name: name,
            address: address,
            isOpen: isOpen,
            statusLabel: statusPill,
            hoursLine: hoursLine,
            facts: facts,
            factsLabel: factsLabel,
            onCall: callShop,
            onDirections: directions,
          ),
        ),
        if (!isOpen)
          PbBanner(
            inset: true,
            tone: BannerTone.warning,
            title: hoursLine != null ? 'Closed now · $hoursLine' : 'Closed right now',
            text: 'You can get your order ready now, and pay once the shop opens.',
          ),
      ], 12)),
      // The offers strip (a design file may hide it: `sections.shop.offers`).
      if (offers.isNotEmpty && context.shows(DesignSection.shopOffers)) ShopOffers(offers: offers),
      if (services.isEmpty)
        const EmptyState(icon: LucideIcons.printer, title: "This shop isn't taking orders in the app right now.", message: 'Try another shop near you.')
      else
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: const PbText('What do you want to print?', variant: TextVariant.title3)),
              const SizedBox(height: 2),
              const PbText('Prices from this shop, GST included.', variant: TextVariant.subhead, tone: TextTone.textSecondary),
            ]),
          ),
          if (missing != null)
            PbBanner(inset: true, tone: BannerTone.info, text: "This shop doesn't offer ${missing.toLowerCase()}. Pick something else here, or go back for another shop."),
          ShopServiceGrid(children: [
            for (var i = 0; i < services.length; i++)
              Builder(builder: (context) {
                final service = services[i];
                final type = '${service.json['service_type']}';
                final tile = serviceInfo(type);
                final continuing = draft.vendor?.id == vendor.id && draft.serviceType == type && draftFiles > 0;
                final progress = continuing ? (type == 'LEGAL_DOCUMENTS' ? 'Continue · saved' : 'Continue · $draftFiles ${draftFiles == 1 ? 'file' : 'files'}') : null;
                return StaggeredIn(
                  index: i,
                  child: ShopServiceTile(
                    label: tile.label,
                    description: serviceDescriptions[type] ?? tile.blurb,
                    price: startingPrice(catalog.json, service.json),
                    progress: progress,
                    icon: tile.icon,
                    tone: tile.tone,
                    selected: preselected == type,
                    onPressed: () => choose(service),
                  ),
                );
              }),
          ]),
        ], 12)),
      PullUpBox(
        by: 4,
        child: MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: Icon(LucideIcons.shield_check, size: 16, color: p.textTertiary)),
              const SizedBox(width: 8),
              const Flexible(
                child: PbText(
                  "Pay in the app, then collect with your pickup code. Full refund if the shop can't print it.",
                  variant: TextVariant.footnote,
                  tone: TextTone.textTertiary,
                ),
              ),
            ]),
          ),
        ),
      ),
    ], 24));
  }

  static int _order(CatalogService service) {
    final index = serviceOrder.indexOf('${service.json['service_type']}');
    return index < 0 ? -1 : index;
  }
}
