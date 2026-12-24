import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/rules.dart' show firstCheckoutStep, serviceLabel;
import '../../features/discovery/discovery_data.dart';
import '../../features/discovery/location.dart';
import '../../features/discovery/shops.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/notifications_bell.dart';
import '../../features/orders/orders_data.dart' show orderSlot;
import '../../ui/ui.dart';
import 'checkout/begin_order.dart';
import 'discovery/home_widgets.dart';
import 'discovery/location_picker_sheet.dart';
import 'discovery/shop_row.dart';

/// A service's line on its Home tile, a third of the card wide.
const _tileHints = {'PASSPORT_PHOTOS': 'Passport size', 'LEGAL_DOCUMENTS': 'Encrypted', 'HARD_BINDING': 'Thesis, reports', 'STATIONERY_ITEMS': 'Pens and files'};

const _sorts = [
  Segment(ShopSort.recommended, 'Suggested'),
  Segment(ShopSort.nearest, 'Nearest'),
  Segment(ShopSort.fastest, 'Fastest'),
  Segment(ShopSort.rating, 'Top rated'),
];

/// Customer "Shops" tab (expoPrintbotApp components/home/CustomerHome.tsx, §6 v4): brand header (greeting, headline,
/// search pill, location chip) → the pickup ticket for a ready order (or a compact active-order card) overlapping the
/// header → "Print something" service tiles → "Shops near you" with segmented sort and shop cards, paged as the list
/// scrolls. `/home?service=PASSPORT_PHOTOS` (from sharing files) shows that service's shops; `/home?focus=search` goes
/// back to the top with the search field focused.
class CustomerHomeScreen extends ConsumerStatefulWidget {
  const CustomerHomeScreen({super.key});

  @override
  ConsumerState<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends ConsumerState<CustomerHomeScreen> {
  final _scroll = ScrollController();
  final _shopsKey = GlobalKey();
  final _searchText = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;
  late final AppLifecycleListener _lifecycle;

  /// Shops already shown for the current list: only the first appearance fades in.
  final _seen = <String>{};
  ShopQuery? _seenFor;
  String? _handledService, _handledFocus;
  bool _repeating = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        // Orders change while the app is in the background (the bell checks itself); shops when they're out of date.
        ref.invalidate(activeOrdersPreviewProvider);
        if (ref.read(shopListProvider.notifier).isStale) unawaited(ref.read(shopListProvider.notifier).refetch());
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Map<String, String> params = const {};
    try {
      params = GoRouterState.of(context).uri.queryParameters;
    } catch (_) {
      return;
    }
    // "Search shops" shortcut: back to the top with the search field focused.
    final focus = params['focus'];
    if (focus == 'search' && _handledFocus != focus) {
      _handledFocus = focus;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
      Timer(const Duration(milliseconds: 350), () {
        if (!mounted) return;
        _searchFocus.requestFocus();
        if (_clearParam('focus')) _handledFocus = null;
      });
    }
    // From "Print shared files": show the shops for that service.
    final service = params['service'];
    if (service != null && serviceOrder.contains(service) && _handledService != service) {
      _handledService = service;
      Future.microtask(() {
        if (mounted) ref.read(homeFilterProvider.notifier).setService(service);
      });
      Timer(const Duration(milliseconds: 350), () {
        if (!mounted) return;
        _scrollToShops();
        if (_clearParam('service')) _handledService = null;
      });
    }
  }

  /// `router.setParams({ name: undefined })`: drops the handled parameter while Home is still the screen shown. False
  /// when something else is on top by now (it stays handled then).
  bool _clearParam(String name) {
    final router = GoRouter.of(context);
    final uri = router.routerDelegate.currentConfiguration.uri;
    if (uri.path != '/home' || !uri.queryParameters.containsKey(name)) return false;
    final rest = {...uri.queryParameters}..remove(name);
    router.go(Uri(path: '/home', queryParameters: rest.isEmpty ? null : rest).toString());
    return true;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _lifecycle.dispose();
    _scroll.dispose();
    _searchText.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// `onEndReached` at half a screen from the end.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final list = ref.read(shopListProvider);
    if (position.extentAfter < position.viewportDimension * 0.5 && list.hasNext && !list.fetchingNext) {
      unawaited(ref.read(shopListProvider.notifier).fetchNextPage());
    }
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) ref.read(homeFilterProvider.notifier).setSearch(text.trim());
    });
  }

  /// Brings the shop list into view, just under the page header.
  void _scrollToShops() {
    final box = _shopsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    // Joined to its search, the header is away by the time the page gets there.
    final top = HidingHeader.joined(context) ? MediaQuery.viewPaddingOf(context).top : HeaderInset.of(_shopsKey.currentContext!);
    final target = math.min(math.max(0.0, viewport.getOffsetToReveal(box, 0).offset - 8 - top), _scroll.position.maxScrollExtent);
    if (Motion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(target, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
  }

  void _pickService(String service) {
    final current = ref.read(homeFilterProvider).service;
    ref.read(homeFilterProvider.notifier).setService(current == service ? null : service);
    // Bring the shop list into view: the customer picks where to print next.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToShops();
    });
  }

  Future<void> _refresh() async {
    Haptics.select();
    await Future.wait([
      ref.read(shopListProvider.notifier).refetch(),
      ref.refresh(activeOrdersPreviewProvider.future).then<void>((_) {}, onError: (_) {}),
    ]);
  }

  Future<void> _locateMe() async {
    final outcome = await ref.read(deviceLocationProvider.notifier).locateMe();
    if (outcome != LocateOutcome.blocked || !mounted) return;
    final open = await confirmAction(
      context,
      title: 'Location is off',
      message: 'Allow location for PrintBot in Settings, or pick your city instead.',
      confirmLabel: 'Open Settings',
      cancelLabel: 'Not now',
    );
    if (open && mounted) await ref.read(deviceLocationProvider.notifier).openSettings();
  }

  void _openLocationSheet(String? currentLabel) => showLocationPickerSheet(
        context,
        currentLabel: currentLabel,
        locating: locatingProvider,
        onUseMyLocation: () => unawaited(_locateMe()),
        onPick: (label, coords, {area, city, state}) => ref.read(deviceLocationProvider.notifier).chooseManual(label, coords, area: area, city: city, state: state),
      );

  void _openShop(ShopRowData shop, LocationReady? location, String? wanted) {
    final params = {
      if (location != null) 'lat': '${location.coords.lat}',
      if (location != null) 'lng': '${location.coords.lng}',
      'service': ?wanted,
    };
    context.push(Uri(path: '/shop/${shop.id}', queryParameters: params.isEmpty ? null : params).toString());
  }

  void _openOrder(String id) => context.push('/home/orders/$id');

  /// "Print at … again": the same start as the shop page, for the shop and service of the last order.
  Future<void> _repeatLastShop(LastShop lastShop) async {
    if (_repeating) return;
    _repeating = true;
    try {
      await beginOrder(context, ref, vendor: DraftVendor(id: lastShop.id, name: lastShop.name), serviceType: lastShop.serviceType);
    } finally {
      _repeating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final location = ref.watch(discoveryLocationProvider);
    final locating = ref.watch(locatingProvider);
    final sort = ref.watch(discoveryStoreProvider.select((s) => s.sort));
    final lastShop = ref.watch(lastShopProvider);
    final filter = ref.watch(homeFilterProvider);
    final wanted = filter.service;
    final search = filter.search;
    final draft = ref.watch(checkoutProvider);
    final list = ref.watch(shopListProvider);

    final ready = location is LocationReady ? location : null;
    final checking = location is LocationChecking;
    final coords = ready?.coords;

    if (_seenFor != list.query) {
      _seenFor = list.query;
      _seen.clear();
    }

    final unique = <String, ShopRowData>{};
    for (final item in list.items) {
      final id = item['id'];
      if (id is String && id.isNotEmpty) unique[id] = toShopRow(item, coords);
    }
    final shops = arrangeShops(unique.values.toList(), sort);

    final activeOrders = homeActiveOrders(ref.watch(activeOrdersPreviewProvider).value ?? const []);
    // The ready order's pickup code lives on the order itself (same request the order screen makes).
    final readyOrder = activeOrders.where((o) => normalizeStatus(o['status']) == 'READY').firstOrNull;
    final readyDetail = readyOrder == null ? null : ref.watch(homeOrderDetailProvider('${readyOrder['id']}')).value;

    final locationLabel = ready?.label;
    final count = shops.length;
    // While another service's list loads, the one before stays up; an empty one says nothing about the new choice.
    final showSkeleton = checking || (ready != null && (list.loading || (list.placeholder && count == 0)));

    // ---- Cards overlapping the header ----
    final topCards = <Widget>[];
    // Offline: the saved orders, code and shops, and when they were saved.
    final offline = offlineNotice(ref, [
      activeOrdersPreviewSlot,
      ?shopListSlot(list.query),
      if (readyOrder != null) orderSlot('${readyOrder['id']}'),
    ], note: customerOfflineNote);
    if (offline != null) topCards.add(KeyedSubtree(key: const ValueKey('offline'), child: offline));
    for (final order in activeOrders) {
      final id = '${order['id']}';
      final isReady = normalizeStatus(order['status']) == 'READY';
      final items = asInt(order['item_count']) ?? 0;
      final shopName = asString(order['vendor_name']) ?? 'Print shop';
      final meta = [items > 0 ? pluralize(items, 'file') : null, formatMoney(asDouble(order['total_price']))];
      if (isReady && readyOrder != null && '${readyOrder['id']}' == id) {
        topCards.add(StaggeredIn(
          key: ValueKey('ticket:$id'),
          index: topCards.length,
          child: PickupTicket(
            shopName: shopName,
            status: order['status'],
            code: asString(readyDetail?['pickup_otp']),
            validUntil: pickupCodeExpiry(readyDetail),
            reference: orderRef(id),
            meta: meta,
            onPressed: () => _openOrder(id),
          ),
        ));
        continue;
      }
      final time = isReady ? 'Pickup code ready' : relativeTime(order['created_at']);
      topCards.add(StaggeredIn(
        key: ValueKey('order:$id'),
        index: topCards.length,
        child: OrderRow(
          title: shopName,
          reference: orderRef(id),
          meta: serviceInfo(order['service_type']).label,
          serviceType: order['service_type'],
          status: order['status'],
          amount: formatMoney(asDouble(order['total_price'])),
          time: time,
          onPressed: () => _openOrder(id),
          semanticLabel: '$shopName, ${orderRef(id)}, ${isReady ? 'pickup code ready' : time}',
        ),
      ));
    }

    final draftService = draft.serviceType;
    final draftFiles = draft.files.length;
    final pendingPayment = draft.pendingPayment;
    if (pendingPayment != null && isPaymentUnresolved(pendingPayment)) {
      topCards.add(StaggeredIn(
        key: const ValueKey('payment'),
        index: topCards.length,
        child: ShortcutCard(
          icon: LucideIcons.clock,
          title: 'Checking your payment',
          subtitle: '${formatMoney(pendingPayment.amount)} to ${pendingPayment.vendorName.isEmpty ? 'the shop' : pendingPayment.vendorName} may have gone through.',
          onPressed: () => context.push('/checkout/pay?resume=1'),
        ),
      ));
    } else if (draft.hasContent && draft.vendor != null) {
      final files = draftFiles > 0 ? ' · ${draftService == 'LEGAL_DOCUMENTS' ? 'document saved' : pluralize(draftFiles, 'file')}' : '';
      topCards.add(StaggeredIn(
        key: const ValueKey('draft'),
        index: topCards.length,
        child: ShortcutCard(
          icon: LucideIcons.shopping_bag,
          title: 'Continue your order',
          subtitle: '${serviceLabel(draftService)} at ${draft.vendor!.name}$files',
          onPressed: () => context.push(firstCheckoutStep(draftService)),
        ),
      ));
    } else if (lastShop != null && activeOrders.isEmpty && context.shows(DesignSection.homePrintAgain)) {
      // "Print at … again" (a design file may hide it: `sections.home.print_again`).
      topCards.add(StaggeredIn(
        key: ValueKey('again:${lastShop.id}'),
        index: topCards.length,
        child: ShortcutCard(
          icon: LucideIcons.rotate_ccw_clock,
          title: 'Print at ${lastShop.name} again',
          subtitle: serviceLabel(lastShop.serviceType),
          onPressed: () => unawaited(_repeatLastShop(lastShop)),
        ),
      ));
    }

    // "Print something" (a design file may hide it: `sections.home.print_something`).
    if (context.shows(DesignSection.homePrintSomething)) {
      topCards.add(PbCard(
        key: const ValueKey('services'),
        padded: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const PanelHeader(icon: LucideIcons.printer, title: 'Print something', subtitle: 'Pick what you need, then a shop near you.'),
            const SizedBox(height: 16),
            // The tiles line up with the card's title (16 dp in).
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ServiceTileGrid(inset: false, children: [
                for (final service in serviceOrder)
                  Builder(builder: (context) {
                    final tile = serviceInfo(service);
                    return ServiceTile(
                      label: service == 'LEGAL_DOCUMENTS' ? 'Legal docs' : tile.label,
                      hint: _tileHints[service] ?? tile.blurb,
                      spoken: '${tile.label}, ${tile.blurb}',
                      icon: tile.icon, tone: tile.tone, selected: wanted == service, onPressed: () => _pickService(service));
                  }),
              ]),
            ),
          ]),
        ),
      ));
    }

    // ---- "Shops near you" ----
    final wantedLabel = wanted != null ? serviceInfo(wanted).label : null;
    // "photos" once the list holds only shops that offer them. An API without that filter sends every shop: then the
    // shop's page marks the service.
    final onlyFor = wantedLabel != null && list.hasData && !list.placeholder && !list.serviceIgnored ? wantedLabel.toLowerCase() : null;
    final more = list.hasNext ? '+' : '';
    final shopsSubtitle = ready != null && !list.loading && !list.placeholder && count > 0
        ? (wantedLabel != null && onlyFor == null
            ? 'Not every shop offers ${wantedLabel.toLowerCase()}. Open one to check.'
            : search.isNotEmpty
                ? '$count$more matching “$search”'
                : '$count$more within $shopRadiusKm km')
        : null;
    final shopsTitle = onlyFor != null ? 'Shops for $onlyFor' : 'Shops near you';

    // Everything under the page header keeps the reading column.
    Widget maxWidth(Widget child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: contentMaxWidth), child: child));
    final gap = context.spacing.stackGap;

    // The page header: "Shops", what the page is for, the bell. The search and the location lead the page.
    final pageHeader = PageHeader(
      title: 'Shops',
      subtitle: 'What are we printing today?',
      actions: const [NotificationsBell()],
      back: false,
    );

    // One block with the header while that hides (hiding_bars.dart); otherwise it leads the page.
    final band =       PageHeaderBand(children: [Padding(
      padding: context.gutter,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(controller: _searchText, focusNode: _searchFocus, placeholder: 'Search shops', textCapitalization: TextCapitalization.words, onChanged: _onSearch),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: BrandChip(
            icon: LucideIcons.map_pin,
            trailingIcon: LucideIcons.chevron_down,
            label: locationLabel != null ? 'Near $locationLabel' : (checking ? 'Finding you…' : 'Choose your location'),
            semanticLabel: locationLabel != null ? 'Near $locationLabel. Change location' : 'Choose your location',
            onPressed: () => _openLocationSheet(locationLabel),
          ),
        ),
      ]),
    )]);
    final joined = HidingHeader.joined(context);

    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!joined) band,
      SizedBox(height: context.spacing.screenTop),
      maxWidth(AnimatedSize(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        curve: Motion.ease,
        alignment: Alignment.topCenter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(topCards, gap)),
      )),
      maxWidth(KeyedSubtree(
        key: _shopsKey,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.press),
            child: ListHeader(
              key: ValueKey('$shopsTitle|$shopsSubtitle|$wantedLabel'),
              title: shopsTitle,
              subtitle: shopsSubtitle,
              trailing: wantedLabel != null ? ClearServiceChip(label: wantedLabel, onPressed: () => ref.read(homeFilterProvider.notifier).setService(null)) : null,
            ),
          ),
          if (ready != null)
            Padding(
              padding: EdgeInsets.fromLTRB(context.spacing.gutter, 0, context.spacing.gutter, gap),
              child: SegmentedControl<ShopSort>(
                semanticLabel: 'Sort shops',
                segments: _sorts,
                value: sort,
                onChanged: (next) => ref.read(discoveryStoreProvider.notifier).setSort(next),
              ),
            )
          else if (!checking)
            FadeSlideIn(
              child: LocationNeeded(
                denied: location is LocationDenied && !location.canAskAgain,
                unavailable: location is LocationUnavailable,
                locating: locating,
                onTurnOn: () => unawaited(_locateMe()),
                onOpenSettings: () => unawaited(ref.read(deviceLocationProvider.notifier).openSettings()),
                onPickCity: () => _openLocationSheet(locationLabel),
              ),
            ),
          if (showSkeleton) const SkeletonRows(count: 4, withLeading: true),
        ]),
      )),
    ]);

    final visibleShops = ready != null && !list.loading ? shops : const <ShopRowData>[];

    Widget? empty;
    if (!showSkeleton && ready != null && visibleShops.isEmpty) {
      empty = list.error
          ? EmptyState(
              tone: TileTone.danger,
              title: "Couldn't load shops.",
              message: 'Check your connection and try again.',
              actionLabel: 'Try again',
              onAction: () => unawaited(ref.read(shopListProvider.notifier).refetch()),
            )
          : EmptyState(
              icon: search.isNotEmpty ? LucideIcons.search_x : LucideIcons.store,
              title: search.isNotEmpty
                  ? 'No shops match “$search”.'
                  : onlyFor != null
                      ? 'No shops for $onlyFor within $shopRadiusKm km.'
                      : 'No shops within $shopRadiusKm km yet.',
              message: onlyFor != null ? (search.isNotEmpty ? 'Only shops for $onlyFor are shown.' : 'Try another area, or look at every shop.') : (search.isNotEmpty ? null : 'Try another area.'),
              actionLabel: onlyFor != null ? 'Show every shop' : (search.isNotEmpty ? null : 'Change location'),
              onAction: onlyFor != null ? () => ref.read(homeFilterProvider.notifier).setService(null) : (search.isNotEmpty ? null : () => _openLocationSheet(locationLabel)),
            );
    }

    final Widget footer;
    if (list.fetchingNext) {
      footer = Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: p.textTertiary)));
    } else if (count > 5 && !list.hasNext && !list.placeholder) {
      footer = PbText("That's every shop${onlyFor != null ? ' for $onlyFor' : ''} within $shopRadiusKm km.", variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center);
    } else {
      footer = const SizedBox(height: 20);
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: brandStatusBar(context),
      child: Scaffold(
        backgroundColor: p.canvas,
        body: HidingHeader(
          header: pageHeader,
          band: band,
          body: (context, headerInset) => RefreshIndicator(
            onRefresh: _refresh,
            edgeOffset: headerInset,
            color: p.accent,
            backgroundColor: p.surface,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(child: HeaderRoom(height: headerInset, brand: true)),
                SliverToBoxAdapter(child: header),
                SliverList.separated(
                  itemCount: visibleShops.length,
                  separatorBuilder: (_, _) => SizedBox(height: gap),
                  itemBuilder: (context, i) {
                    final shop = visibleShops[i];
                    return maxWidth(_AppearOnce(
                      key: ValueKey('shop:${shop.id}'),
                      animate: i < 8 && _seen.add(shop.id),
                      index: i,
                      child: ShopRow(shop: shop, onPressed: () => _openShop(shop, ready, wanted)),
                    ));
                  },
                ),
                if (empty != null) SliverToBoxAdapter(child: maxWidth(empty)),
                SliverToBoxAdapter(
                  child: maxWidth(Container(
                    margin: const EdgeInsets.symmetric(vertical: 20),
                    constraints: const BoxConstraints(minHeight: 20),
                    alignment: Alignment.center,
                    child: footer,
                  )),
                ),
                SliverToBoxAdapter(child: SizedBox(height: TabBarInset.of(context))),
                HeaderFiller(inset: headerInset),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A shop card that fades in the first time it appears in a list, and stays put when it is rebuilt or scrolled back to.
class _AppearOnce extends StatefulWidget {
  const _AppearOnce({super.key, required this.animate, required this.index, required this.child});
  final bool animate;
  final int index;
  final Widget child;

  @override
  State<_AppearOnce> createState() => _AppearOnceState();
}

class _AppearOnceState extends State<_AppearOnce> {
  late final bool _animate = widget.animate;

  @override
  Widget build(BuildContext context) => _animate ? StaggeredIn(index: widget.index, child: widget.child) : widget.child;
}
