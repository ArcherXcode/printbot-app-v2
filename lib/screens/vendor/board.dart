import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/offline/network_status.dart';
import '../../core/push/push.dart' show pushPermissionProvider;
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/board_logic.dart';
import 'labels/label_printing.dart';
import 'logic/vendor_format.dart';
import 'vendor_order.dart';
import 'widgets/animated_items.dart';
import 'widgets/reject_sheet.dart';
import 'widgets/screen_focus.dart';
import 'widgets/vendor_actions.dart';
import 'widgets/verify_code_sheet.dart';
import '../../features/device/device_model.dart' show playNotificationSound;
import '../../features/offline/offline.dart';
import '../../features/orders/common.dart';
import '../../features/orders/notifications_bell.dart';

const _emptyIcon = {'PAID': LucideIcons.inbox, 'ACCEPTED': LucideIcons.circle_check, 'PRINTING': LucideIcons.printer, 'READY': LucideIcons.package_check};

/// Shop "Orders" tab, the counter (expoPrintbotApp components/vendor/VendorBoard.tsx): brand header (shop name, Open/
/// Closed switch, "Verify code", "Past orders") → segmented New / Accepted /
/// Printing / Ready → order cards with one action, swipe for Accept / Reject. Polls every 15 s while in front; a new
/// order buzzes, says so and is highlighted for a few seconds.
class VendorBoardScreen extends ConsumerStatefulWidget {
  const VendorBoardScreen({super.key});

  @override
  ConsumerState<VendorBoardScreen> createState() => _VendorBoardScreenState();
}

class _VendorBoardScreenState extends ConsumerState<VendorBoardScreen> {
  String _column = 'PAID';
  // Made in initState: a first use in dispose would look up the ProviderScope from a deactivated element.
  late final VendorActions _actions;
  final _timers = <Timer>[];
  Timer? _highlightTimer;
  Set<String>? _knownNew;
  Set<String> _highlighted = const {};
  DateTime _now = DateTime.now();
  bool _updatingShop = false;
  String? _handledVerify;

  /// The order whose print ticket is open beside the board on wide windows and foldables; phones push it.
  String? _open;

  void _openOrder(String id) {
    if (ListDetail.showsBoth(context)) {
      setState(() => _open = id);
    } else {
      context.push('/vendor-order/$id');
    }
  }

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _actions = VendorActions(ProviderScope.containerOf(context, listen: false))..addListener(_changed);
    // A new order while the board is open: haptic + toast, and the row is highlighted for a few seconds.
    ref.listenManual(openVendorOrdersProvider, (_, next) {
      final orders = next.value;
      if (orders == null) return;
      final paid = groupByColumn(orders)['PAID']!;
      final fresh = freshOrders(_knownNew, paid);
      if (fresh.isNotEmpty) {
        Haptics.success();
        final first = fresh.first;
        Toasts.info('New order ${orderRef(first['id'])} · ${formatPrice(first['total_price'])}');
        // Its push makes the sound, unless this phone doesn't show PrintBot's notifications.
        if (ref.read(pushPermissionProvider).value?.granted == false) playNotificationSound().ignore();
        setState(() => _highlighted = {for (final order in fresh) '${order['id']}'});
        _highlightTimer?.cancel();
        _highlightTimer = Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _highlighted = const {});
        });
      }
      _knownNew = {for (final order in paid) '${order['id']}'};
    }, fireImmediately: true);

    _timers.addAll([
      // The board polls while it's in front (pushes also refresh it).
      pollWhile(const Duration(seconds: 15), () => isInFront(context), () => ref.invalidate(openVendorOrdersProvider)),
      // Waiting for approval or suspended: look again every 30 s, as the push about it may not arrive. No prices yet:
      // check again too, as prices can be set on the web.
      pollWhile(const Duration(seconds: 30), () => mounted, () {
        final vendor = _vendor;
        final status = asString(vendor?['status']);
        if (status != null && status != 'approved' && isInFront(context)) ref.read(sessionProvider.notifier).refreshProfile().ignore();
        final id = asString(vendor?['id']);
        if (status == 'approved' && id != null && ref.read(shopHasPricesProvider(id)).value == false) ref.invalidate(shopHasPricesProvider(id));
      }),
      Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      }),
    ]);
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _highlightTimer?.cancel();
    _actions.removeListener(_changed);
    _actions.dispose();
    super.dispose();
  }

  Json? get _vendor {
    final vendor = ref.read(sessionProvider).vendor;
    return vendor.isEmpty ? null : vendor;
  }

  Future<void> _refresh() async {
    await Future.wait([
      ref.refresh(openVendorOrdersProvider.future).then<void>((_) {}, onError: (_) {}),
      ref.read(sessionProvider.notifier).refreshProfile().then<void>((_) {}, onError: (_) {}),
    ]);
  }

  /// Optimistic, like Expo's cache update: the signed-in shop's profile flips right away and rolls back on error.
  Future<void> _toggleOpen(bool next, String? opensAt) async {
    if (refuseOffline(ref.read(networkStatusProvider), next ? 'Opening the shop' : 'Closing the shop')) return;
    final session = ref.read(sessionProvider.notifier);
    session.patchVendor({'is_open': next});
    setState(() => _updatingShop = true);
    try {
      await ref.read(vendorApiProvider).updateBusiness({'is_open': next});
      Toasts.success(
        next ? 'Shop is open' : 'Shop is closed',
        description: !next ? shopClosedNote : (opensAt != null ? 'Your opening hours start at $opensAt.' : 'Customers can order now.'),
      );
      await ref.read(sessionProvider.notifier).refreshProfile().catchError((_) {});
    } catch (error) {
      session.patchVendor({'is_open': !next});
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _updatingShop = false);
    }
  }

  void _act(Json order, List<Json> ready) {
    final spec = nextAction(order['status']);
    if (spec == null) return;
    if (refuseOffline(ref.read(networkStatusProvider), offlineActionName(spec.action))) return;
    if (spec.action == VendorAction.verify) {
      showVerifyCodeSheet(context, readyOrders: ready, orderId: '${order['id']}');
    } else {
      _actions.run(spec.action, '${order['id']}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final vendor = session.vendor.isEmpty ? null : session.vendor;
    final ordersAsync = ref.watch(openVendorOrdersProvider);
    final orders = ordersAsync.value ?? const <Json>[];
    final byColumn = groupByColumn(orders);
    final loading = ordersAsync.isLoading && !ordersAsync.hasValue;
    final failed = ordersAsync.hasError && !ordersAsync.isLoading;
    final online = isOnline(ref);

    // "Verify code" home-screen shortcut (`/board?verify=1`): open the pickup-code sheet straight away.
    final verifyParam = GoRouterState.of(context).uri.queryParameters['verify'];
    if (verifyParam == '1' && _handledVerify != verifyParam) {
      _handledVerify = verifyParam;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        context.go('/board');
        showVerifyCodeSheet(context, readyOrders: byColumn['READY']!);
      });
    } else if (verifyParam == null) {
      _handledVerify = null;
    }

    final isOpen = vendor != null ? toBool(vendor['is_open']) : true;
    // Switched on but outside the opening hours: the server refuses payments until then.
    final opensAt = shopOpensAt(vendor, now: _now);
    final status = asString(vendor?['status']);
    final vendorId = asString(vendor?['id']);
    // An approved shop without a single priced service: customers can open its page but not order.
    final noPrices = status == 'approved' && vendorId != null && ref.watch(shopHasPricesProvider(vendorId)).value == false;
    final shopName = (asString(vendor?['business_legal_name']) ?? '').trim().isNotEmpty ? asString(vendor?['business_legal_name'])!.trim() : 'Your shop';
    final visible = byColumn[_column]!;
    final placedClosed = byColumn['PAID']!.where((order) => asBool(order['closed_when_placed']) == true).length;

    // Shops with a label printer: packages still without their sticker.
    final withoutLabel = online && (ref.watch(labelSettingsProvider).value?.enabled ?? false) ? ordersWithoutLabel(byColumn['READY']!) : const <String>[];

    final openState = !isOpen ? 'Closed' : (opensAt != null ? 'Outside opening hours' : 'Open for orders');
    // The voltrack page header: "Orders", whether the shop takes orders as a tag, the shop's name.
    final header = PageHeader(
      title: 'Orders',
      back: false,
      tags: [
        Pill(label: !isOpen ? 'Closed' : (opensAt != null ? 'Opens $opensAt' : 'Open'), tone: !isOpen ? StatusTone.neutral : (opensAt != null ? StatusTone.warning : StatusTone.success), ring: true),
      ],
      subtitle: shopName,
      actions: const [NotificationsBell()],
    );
    final lead = <Widget>[
      _OpenRow(
        isOpen: isOpen,
        title: openState,
        text: !isOpen
            ? shopClosedNote
            : noPrices
                ? 'Set your prices to get orders.'
                : (opensAt != null ? 'You open at $opensAt. Customers can already order.' : 'Customers can order now.'),
        onChanged: _updatingShop || vendor == null ? null : (next) => _toggleOpen(next, opensAt),
      ),
      Padding(
        padding: context.gutter,
        child: Row(children: [
          Expanded(
            child: PbButton(
              size: ButtonSize.md,
              icon: LucideIcons.key_round,
              label: 'Verify code',
              semanticLabel: 'Verify a pickup code',
              fullWidth: true,
              onPressed: () {
                if (refuseOffline(ref.read(networkStatusProvider), 'Checking a pickup code')) return;
                showVerifyCodeSheet(context, readyOrders: byColumn['READY']!);
              },
            ),
          ),
          SizedBox(width: context.spacing.stackGap),
          Expanded(
            child: PbButton(
              variant: ButtonVariant.secondary,
              size: ButtonSize.md,
              icon: LucideIcons.rotate_ccw_clock,
              label: 'Past orders',
              fullWidth: true,
              onPressed: () => context.push('/past-orders'),
            ),
          ),
        ]),
      ),
    ];

    Widget list;
    if (loading) {
      list = const SkeletonRows(key: ValueKey('loading'), count: 4, withLeading: true);
    } else if (visible.isEmpty) {
      list = failed
          ? const SizedBox(key: ValueKey('failed'))
          : EmptyState(
              key: ValueKey('empty-$_column'),
              icon: _emptyIcon[_column],
              tone: _column == 'READY' ? TileTone.success : TileTone.brand,
              title: boardEmptyText[_column]!,
              message: _column == 'PAID' ? (!isOpen || opensAt != null ? 'Orders placed while you are closed wait here.' : 'New orders appear here with a sound.') : null,
            );
    } else {
      list = AnimatedItems(
        key: ValueKey('list-$_column'),
        items: [
          for (final order in visible)
            KeyedItem(
              '${order['id']}',
              SwipeActions(
                card: true,
                // Offline, nothing on an order can change.
                enabled: online && canReject(order['status']),
                actions: [
                  if (normalizeStatus(order['status']) == 'PAID')
                    SwipeAction(label: 'Accept', tone: SwipeTone.accent, onPressed: () => _actions.run(VendorAction.accept, '${order['id']}')),
                  SwipeAction(label: 'Reject', tone: SwipeTone.danger, onPressed: () => showRejectSheet(context, orderId: '${order['id']}', amount: order['total_price'])),
                ],
                child: BoardRow(
                  order: order,
                  now: _now,
                  highlighted: _highlighted.contains('${order['id']}'),
                  // With the ticket open beside the board, its row stays marked.
                  selected: _open == '${order['id']}' && ListDetail.showsBoth(context),
                  pending: _actions.pendingFor('${order['id']}'),
                  onOpen: () => _openOrder('${order['id']}'),
                  onAction: online ? () => _act(order, byColumn['READY']!) : null,
                ),
              ),
            ),
        ],
      );
    }

    return ListDetail(
      detail: _open == null ? null : VendorOrderScreen(key: ValueKey(_open), orderId: _open!),
      placeholder: const _NoTicketOpen(),
      list: PbScreen(
      navBar: NavBarStyle.none,
      header: header,
      onRefresh: _refresh,
      children: [
        ...lead,
        SegmentBar<String>(
          semanticLabel: 'Order stage',
          segments: [for (final column in boardColumns) Segment(column.$1, column.$2, count: byColumn[column.$1]!.length)],
          value: _column,
          onChanged: (next) => setState(() => _column = next),
        ),
        if (status == 'pending')
          const PbBanner(inset: true, tone: BannerTone.warning, title: 'Waiting for approval', text: "We're checking your shop details. Orders start once the shop is approved."),
        if (status == 'rejected')
          PbBanner(inset: true, tone: BannerTone.danger, title: 'Shop not approved', text: asString(vendor?['rejection_reason']) ?? 'Contact support to fix your shop details.'),
        if (status == 'suspended')
          PbBanner(
            inset: true,
            tone: BannerTone.danger,
            title: 'Shop suspended',
            text:
                "${asString(vendor?['suspended_reason']) != null ? '${asString(vendor?['suspended_reason'])!.replaceFirst(RegExp(r'\.$'), '')}. ' : ''}Customers can't find the shop and you can't take or hand over orders. Contact support@printbot.cloud.",
          ),
        if (noPrices)
          PbBanner(
            inset: true,
            tone: BannerTone.warning,
            icon: LucideIcons.indian_rupee,
            title: 'Set your prices',
            text: "Customers can't order from you yet: none of your services has a price.",
            actionLabel: 'Set prices',
            onAction: () => context.push('/prices'),
          ),
        if (placedClosed > 0)
          PbBanner(
            inset: true,
            tone: BannerTone.warning,
            title: placedClosed == 1 ? '1 order came in while you were closed' : '$placedClosed orders came in while you were closed',
            text: 'Check the files and accept or reject ${placedClosed == 1 ? 'it' : 'them'} in your first hour after opening. The customer gets a full refund if you reject.',
          ),
        if (_column == 'READY' && withoutLabel.isNotEmpty)
          PbBanner(
            inset: true,
            tone: BannerTone.info,
            icon: LucideIcons.tag,
            title: withoutLabel.length == 1 ? '1 ready order has no pickup label' : '${withoutLabel.length} ready orders have no pickup label',
            text: 'Stick it on the package, so you find it when the customer says the code.',
            actionLabel: withoutLabel.length == 1 ? 'Print label' : 'Print labels',
            onAction: () => printLabels(ProviderScope.containerOf(context, listen: false), withoutLabel.take(50).toList()),
          ),
        offlineNotice(ref, const [vendorBoardSlot], note: shopOfflineNote),
        if (failed && orders.isEmpty)
          PbBanner(inset: true, tone: BannerTone.danger, text: "Couldn't load orders. Check your connection.", actionLabel: 'Try again', onAction: () => ref.invalidate(openVendorOrdersProvider)),
        SmoothSwitcher(child: list),
      ],
      ),
    );
  }
}

/// The ticket pane before an order is chosen (wide windows and foldables).
class _NoTicketOpen extends StatelessWidget {
  const _NoTicketOpen();

  @override
  Widget build(BuildContext context) => const ListDetailPlaceholder(
        empty: EmptyState(icon: LucideIcons.receipt_text, title: 'Choose an order', message: 'Its print ticket, files and actions open here.'),
      );
}

/// "Open for orders" with the Open/Closed switch: a card in the gutter (the web app's "Taking orders").
class _OpenRow extends StatelessWidget {
  const _OpenRow({required this.isOpen, required this.title, required this.text, required this.onChanged});
  final bool isOpen;
  final String title, text;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => PbCard(
        padded: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(children: [
            IconTile(LucideIcons.store, tone: isOpen ? TileTone.success : TileTone.neutral, size: 36, iconSize: 18),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, const Duration(milliseconds: 200)),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: Column(key: ValueKey('$title|$text'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(title, variant: TextVariant.calloutStrong),
                  PbText(text, variant: TextVariant.footnote, tone: TextTone.textSecondary),
                ]),
              ),
            ),
            const SizedBox(width: 12),
            PbSwitch(semanticLabel: 'Shop open', value: isOpen, onChanged: onChanged),
          ]),
        ),
      );
}

/// One order on the board: the customer, ref, what to print and the total, the status and the time left (amber under
/// 6 h, red under 1 h), and its one action.
class BoardRow extends StatelessWidget {
  const BoardRow({super.key, required this.order, required this.now, required this.highlighted, required this.pending, required this.onOpen, required this.onAction, this.selected = false});
  final Json order;
  final DateTime now;
  final bool highlighted, pending, selected;
  final VoidCallback onOpen;

  /// Null while offline: the button shows, disabled.
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final spec = nextAction(order['status']);
    final what = boardRowWhat(order);
    final time = boardRowTime(order, now);
    final customer = firstName(order['customer_name']).isNotEmpty ? firstName(order['customer_name']) : 'Customer';
    final ref = orderRef(order['id']);
    return OrderRow(
      title: customer,
      reference: ref,
      meta: what,
      serviceType: order['service_type'],
      status: order['status'],
      audience: Audience.vendor,
      time: time.text,
      timeTone: asString(order['pickup_otp']) != null ? TextTone.text : switch (time.tone) { DeadlineTone.danger => TextTone.dangerText, DeadlineTone.warning => TextTone.warningText, DeadlineTone.neutral => TextTone.textTertiary },
      highlighted: highlighted,
      selected: selected,
      onPressed: onOpen,
      semanticLabel: 'Order $ref from $customer, $what, ${time.text}',
      semanticHint: 'Opens the print ticket',
      action: spec == null
          ? null
          : PbButton(
              size: ButtonSize.sm,
              label: spec.short,
              variant: spec.action == VendorAction.accept ? ButtonVariant.primary : ButtonVariant.tinted,
              loading: pending,
              semanticLabel: '${spec.label}, order $ref',
              onPressed: onAction,
            ),
    );
  }
}
