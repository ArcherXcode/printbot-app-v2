import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/offline/network_status.dart';
import '../../core/navigation.dart' show rootNavigatorKey;
import '../../core/push/push_payload.dart' show isAppUpdate, noticeTarget, opensSecureDevices;
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/common.dart';
import '../../features/orders/notifications_bell.dart';
import '../../features/update/app_update.dart' show appUpdateProvider;
import '../../features/update/update_widgets.dart' show showUpdateSheet;
import '../../ui/ui.dart';
import 'orders/order_format.dart';

typedef NotificationKind = ({IconData icon, TileTone tone, String? title});

/// Icon tile and title for a notification `type` (matches push `data.type`, e.g. `order.ready`). Titles are the push
/// titles the server sends, so the list reads like the notification the person received.
const Map<String, NotificationKind> _kinds = {
  'order.new': (icon: LucideIcons.shopping_bag, tone: TileTone.brand, title: 'New order received'),
  'order.new_closed': (icon: LucideIcons.shopping_bag, tone: TileTone.neutral, title: "New order while you're closed"),
  'order.opening': (icon: LucideIcons.shopping_bag, tone: TileTone.warning, title: 'Orders from while you were closed'),
  'order.opening_reminder': (icon: LucideIcons.clock, tone: TileTone.warning, title: 'Orders still waiting for you'),
  'order.shop_open': (icon: LucideIcons.store, tone: TileTone.success, title: 'The shop is open'),
  'payment.success': (icon: LucideIcons.credit_card, tone: TileTone.success, title: 'Payment received'),
  'order.accepted': (icon: LucideIcons.clipboard_check, tone: TileTone.brand, title: 'Order accepted'),
  'order.printing': (icon: LucideIcons.printer, tone: TileTone.brand, title: 'Printing started'),
  'order.ready': (icon: LucideIcons.package_check, tone: TileTone.success, title: 'Ready for pickup'),
  'order.code_changed': (icon: LucideIcons.tag, tone: TileTone.warning, title: 'Pickup code changed'),
  'order.completed': (icon: LucideIcons.check_check, tone: TileTone.neutral, title: 'Order collected'),
  'order.pickup_reminder': (icon: LucideIcons.hourglass, tone: TileTone.warning, title: 'Your order is waiting'),
  'order.uncollected': (icon: LucideIcons.package_x, tone: TileTone.warning, title: 'Order not collected'),
  'order.rejected': (icon: LucideIcons.circle_x, tone: TileTone.danger, title: 'Order declined — refund started'),
  'order.expiry_warning': (icon: LucideIcons.clock, tone: TileTone.warning, title: 'Order deadline approaching'),
  'order.expired': (icon: LucideIcons.timer_off, tone: TileTone.neutral, title: 'Order expired — refund started'),
  'refund.initiated': (icon: LucideIcons.rotate_ccw, tone: TileTone.warning, title: 'Refund started'),
  'refund.processed': (icon: LucideIcons.rotate_ccw, tone: TileTone.success, title: 'Refund sent'),
  'refund.failed': (icon: LucideIcons.rotate_ccw, tone: TileTone.danger, title: 'Refund failed'),
  'refund.declined': (icon: LucideIcons.circle_x, tone: TileTone.danger, title: 'Refund declined'),
  'payment.flagged': (icon: LucideIcons.shield_exclamation_point, tone: TileTone.danger, title: 'Payment needs attention'),
  'vendor.approved': (icon: LucideIcons.badge_check, tone: TileTone.success, title: 'Shop approved'),
  'vendor.rejected': (icon: LucideIcons.store, tone: TileTone.danger, title: 'Shop application update'),
  'vendor.suspended': (icon: LucideIcons.shield_exclamation_point, tone: TileTone.danger, title: 'Shop suspended'),
  'inventory.low_stock': (icon: LucideIcons.package, tone: TileTone.warning, title: 'Inventory alert'),
  'inventory.stock_out': (icon: LucideIcons.package_x, tone: TileTone.danger, title: 'Inventory alert'),
  'support.message': (icon: LucideIcons.message_circle, tone: TileTone.brand, title: 'New support message'),
  'support.status': (icon: LucideIcons.message_circle, tone: TileTone.brand, title: 'Support request updated'),
  'support.chat': (icon: LucideIcons.messages_square, tone: TileTone.brand, title: 'Reply from PrintBot support'),
  'document.edited': (icon: LucideIcons.file_pen, tone: TileTone.legal, title: 'Legal document edited'),
  'security.device_added': (icon: LucideIcons.shield_check, tone: TileTone.warning, title: 'New device for secure documents'),
  'security.sign_in': (icon: LucideIcons.log_in, tone: TileTone.warning, title: 'New sign-in'),
  'security.password_changed': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Password changed'),
  'security.two_factor_on': (icon: LucideIcons.shield_check, tone: TileTone.success, title: 'Two-step verification on'),
  'security.two_factor_off': (icon: LucideIcons.shield_exclamation_point, tone: TileTone.warning, title: 'Two-step verification off'),
  'security.passkey_added': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Passkey added'),
  'security.passkey_removed': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Passkey removed'),
  'security.google_linked': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Google sign-in added'),
  'security.google_unlinked': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Google sign-in removed'),
  'security.recovery_codes_created': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'New recovery codes'),
  'security.recovery_code_used': (icon: LucideIcons.key_round, tone: TileTone.warning, title: 'Recovery code used'),
  'payout.sent': (icon: LucideIcons.landmark, tone: TileTone.success, title: 'Payout sent'),
  'review.new': (icon: LucideIcons.star, tone: TileTone.brand, title: 'New review'),
  'vendor.applied': (icon: LucideIcons.store, tone: TileTone.brand, title: 'New shop to approve'),
  'app.update': (icon: LucideIcons.download, tone: TileTone.brand, title: 'Update available'),
};

NotificationKind notificationKind(Object? type) {
  final key = '${type ?? ''}'.toLowerCase();
  final known = _kinds[key];
  if (known != null) return known;
  if (key.startsWith('refund.')) return (icon: LucideIcons.rotate_ccw, tone: TileTone.warning, title: null);
  if (key.startsWith('order.')) return (icon: LucideIcons.package, tone: TileTone.brand, title: null);
  if (key.startsWith('auth.')) return (icon: LucideIcons.key_round, tone: TileTone.neutral, title: null);
  if (key.startsWith('support.')) return (icon: LucideIcons.message_circle, tone: TileTone.brand, title: null);
  if (key.startsWith('vendor.')) return (icon: LucideIcons.store, tone: TileTone.brand, title: null);
  if (key.startsWith('document.')) return (icon: LucideIcons.file_pen, tone: TileTone.legal, title: null);
  if (key.startsWith('security.')) return (icon: LucideIcons.shield_exclamation_point, tone: TileTone.warning, title: null);
  return (icon: LucideIcons.bell, tone: TileTone.brand, title: null);
}

/// lib/navigation/tabLinks.ts and webDashboard.ts: where a notification without an order leads.
bool isStockAlert(Object? type) => '${type ?? ''}'.toLowerCase().startsWith('inventory.');
bool isSupportUpdate(Object? type) => '${type ?? ''}'.toLowerCase().startsWith('support.');

/// A reply in the live chat (`support.chat`): opens the chat for customers and shops.
bool _isChatReply(Object? type) => '${type ?? ''}'.toLowerCase() == 'support.chat';

/// Today / Yesterday / Earlier, keeping the server's newest-first order inside each group.
List<({String key, String title, List<Json> items})> groupNotificationsByDay(List<Json> items, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final startOfToday = DateTime(today.year, today.month, today.day);
  final startOfYesterday = startOfToday.subtract(const Duration(days: 1));
  final groups = [
    (key: 'today', title: 'Today', items: <Json>[]),
    (key: 'yesterday', title: 'Yesterday', items: <Json>[]),
    (key: 'earlier', title: 'Earlier', items: <Json>[]),
  ];
  for (final item in items) {
    final time = asDate(item['created_at']);
    if (time != null && !time.isBefore(startOfToday)) {
      groups[0].items.add(item);
    } else if (time != null && !time.isBefore(startOfYesterday)) {
      groups[1].items.add(item);
    } else {
      groups[2].items.add(item);
    }
  }
  return groups.where((group) => group.items.isNotEmpty).toList();
}

/// Opens a support conversation, or the list of them when the notification doesn't say which one (tabLinks.ts).
void openSupportTicket(BuildContext context, Role? role, String? ticketId) {
  if (role == Role.admin) {
    ticketId != null ? context.push('/admin-ticket/$ticketId') : context.go('/more/tickets');
    return;
  }
  ticketId != null ? context.push('/support/ticket/$ticketId') : context.push('/support');
}

/// Notifications (expoPrintbotApp app/(private)/(notifications)/notifications.tsx, every role): a cobalt hero → a
/// card overlapping it with the unread count, "Mark all read" and "Clear all" → newest first, grouped by day in cards; unread rows
/// are bold with a brand dot; tapping one opens its order for your role; its ⋯ menu marks
/// it read or clears it, and so does swiping it left. Cleared ones stay on the server's records but aren't sent to the
/// apps any more. Checks again every 30 s while open.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> with ReloadOnResume {
  int _pages = 1;
  bool _markingAll = false, _clearingAll = false;

  /// Cleared here; hidden at once, before the list loads again.
  final _cleared = <String>{};
  PageOf<Json>? _previous;
  Timer? _poll;

  int get _limit => math.min(_pages * 30, 100);

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && screenIsLive(context)) ref.invalidate(notificationHistoryProvider(_limit));
    });
  }

  @override
  void reloadOnResume() => ref.invalidate(notificationHistoryProvider);

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _markRead(String id) async {
    try {
      await ref.read(apiClientProvider).patch('/notifications/${Uri.encodeComponent(id)}/read');
      ref.invalidate(notificationHistoryProvider);
    } catch (error) {
      toastApiError(error);
    }
  }

  Future<void> _markAllRead() async {
    if (refuseOffline(ref.read(networkStatusProvider), 'Marking them read')) return;
    setState(() => _markingAll = true);
    try {
      await ref.read(apiClientProvider).patch('/notifications/read-all');
      ref.invalidate(notificationHistoryProvider);
    } catch (error) {
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _clear(String id) async {
    if (refuseOffline(ref.read(networkStatusProvider), 'Clearing notifications')) return;
    try {
      await ref.read(apiClientProvider).delete('/notifications/${Uri.encodeComponent(id)}');
    } catch (error) {
      toastApiError(error);
      return;
    }
    if (!mounted) return;
    setState(() => _cleared.add(id));
    ref.invalidate(notificationHistoryProvider);
  }

  Future<void> _clearAll(List<Json> shown) async {
    if (refuseOffline(ref.read(networkStatusProvider), 'Clearing notifications')) return;
    final ok = await confirmAction(
      context,
      title: 'Clear all notifications?',
      message: "Your list is emptied here and on your other devices. Your orders aren't affected.",
      confirmLabel: 'Clear all',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _clearingAll = true);
    try {
      await ref.read(apiClientProvider).delete('/notifications');
      if (!mounted) return;
      _cleared.addAll([for (final item in shown) ?asString(item['id'])]);
      _pages = 1;
      ref.invalidate(notificationHistoryProvider);
    } catch (error) {
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _clearingAll = false);
    }
  }

  void _menu(Json item, String title) {
    final id = asString(item['id']);
    if (id == null) return;
    showActionSheet(context, title: title, options: [
      if (item['read_at'] == null) SheetOption('Mark as read', () => _markRead(id)),
      SheetOption('Clear', () => _clear(id), destructive: true),
    ]);
  }

  void _open(Json item) {
    final id = asString(item['id']);
    if (item['read_at'] == null && id != null) _markRead(id);
    final type = item['type'];
    final role = ref.read(sessionProvider).role;
    final notice = noticeTarget(type, role);
    if (notice != null) {
      if (isAppUpdate(type)) ref.read(appUpdateProvider.notifier).check(force: true).ignore();
      notice.tab ? context.go(notice.path) : context.push(notice.path);
      if (isAppUpdate(type)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final root = rootNavigatorKey.currentContext;
          if (root != null) showUpdateSheet(root);
        });
      }
      return;
    }
    if (isStockAlert(type)) {
      context.push('/stationery');
      return;
    }
    if (_isChatReply(type) && role != Role.admin) {
      context.push('/support/chat');
      return;
    }
    if (isSupportUpdate(type)) {
      openSupportTicket(context, role, asString(item['ticket_id']));
      return;
    }
    final orderId = asString(item['order_id']);
    if (orderId == null) {
      // A failed refund of a payment that never became an order: its list is the only place it shows.
      if (type == 'refund.failed' && role == Role.admin) context.go('/money?tab=refunds&status=failed&at=${DateTime.now().millisecondsSinceEpoch}');
      return;
    }
    switch (role) {
      case Role.vendor:
        context.push('/vendor-order/$orderId');
      case Role.admin:
        context.push('/admin-order/$orderId');
      default:
        // From above the tabs: back to the Orders tab, with the order opened over its list.
        context.go('/orders/$orderId');
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(notificationHistoryProvider(_limit));
    if (query.value != null) _previous = query.value;
    final data = query.value ?? _previous;
    final loaded = data?.items ?? const <Json>[];
    final items = _cleared.isEmpty ? loaded : [for (final item in loaded) if (!_cleared.contains(item['id'])) item];
    final groups = groupNotificationsByDay(items);
    final total = data?.total ?? 0;
    final unreadCount = items.where((item) => item['read_at'] == null).length;
    final hasUnread = unreadCount > 0;
    final hasMore = loaded.length < total && loaded.length < 100;
    final loading = data == null && query.isLoading;

    final Widget header;
    if (loading) {
      header = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (items.isEmpty) {
      header = query.hasError
          ? EmptyState(
              key: const ValueKey('error'),
              card: true,
              tone: TileTone.danger,
              title: "Couldn't load notifications.",
              message: 'Check your connection and try again.',
              actionLabel: 'Try again',
              onAction: () => ref.invalidate(notificationHistoryProvider(_limit)),
            )
          : const EmptyState(key: ValueKey('empty'), card: true, icon: LucideIcons.bell, title: 'No notifications yet.', message: 'Order updates and refunds show up here.');
    } else {
      header = PbCard(
        key: const ValueKey('summary'),
        padded: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              child: IconTile(hasUnread ? LucideIcons.bell : LucideIcons.check_check, key: ValueKey(hasUnread), tone: hasUnread ? TileTone.brand : TileTone.success, size: 40),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.press),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: Column(
                  key: ValueKey(unreadCount),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PbText(hasUnread ? '$unreadCount unread' : "You're all caught up", variant: TextVariant.headline, tabular: true),
                    PbText(hasUnread ? 'Tap one to open it.' : 'New updates show up here.', variant: TextVariant.footnote, tone: TextTone.textSecondary),
                  ],
                ),
              ),
            ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              if (hasUnread) ...[
                Expanded(child: PbButton(label: 'Mark all read', icon: LucideIcons.check_check, variant: ButtonVariant.tinted, size: ButtonSize.sm, fullWidth: true, loading: _markingAll, onPressed: _markAllRead)),
                const SizedBox(width: 12),
              ],
              Expanded(child: PbButton(label: 'Clear all', icon: LucideIcons.trash, variant: ButtonVariant.secondary, size: ButtonSize.sm, fullWidth: true, loading: _clearingAll, onPressed: () => _clearAll(items))),
            ]),
          ]),
        ),
      );
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Notifications',
      brandHeader: const BrandHero(icon: LucideIcons.bell, eyebrow: 'Order updates and alerts', title: 'Notifications'),
      onRefresh: () => ref.refresh(notificationHistoryProvider(_limit).future),
      children: [
        SmoothSwitcher(child: header),
        offlineNotice(ref, [notificationsSlot(_limit)]),
        if (!loading && groups.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var g = 0; g < groups.length; g++) ...[
              if (g > 0) const SizedBox(height: 24),
              StaggeredIn(
                index: g,
                child: ListSection(header: groups[g].title, children: [
                  for (var i = 0; i < groups[g].items.length; i++)
                    _NotificationRow(
                      key: ValueKey(groups[g].items[i]['id']),
                      item: groups[g].items[i],
                      separator: i < groups[g].items.length - 1,
                      onPressed: () => _open(groups[g].items[i]),
                      onMenu: (title) => _menu(groups[g].items[i], title),
                      onRead: () => _markRead('${groups[g].items[i]['id']}'),
                      onClear: () => _clear('${groups[g].items[i]['id']}'),
                    ),
                ]),
              ),
            ],
            if (hasMore)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Center(
                  child: PbButton(
                    label: 'Show older',
                    variant: ButtonVariant.plain,
                    loading: query.isLoading || query.isRefreshing,
                    onPressed: () => setState(() => _pages++),
                  ),
                ),
              ),
          ]),
      ],
    );
  }
}

const _tile = 40.0;
const _gap = 12.0;

/// One notification inside a day card: kind tile · title (bold when unread) · message · ref and time · unread dot.
class _NotificationRow extends StatelessWidget {
  const _NotificationRow({super.key, required this.item, required this.onPressed, required this.separator, required this.onMenu, required this.onRead, required this.onClear});
  final Json item;
  final VoidCallback onPressed;
  final bool separator;
  final ValueChanged<String> onMenu;
  final VoidCallback onRead, onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final unread = item['read_at'] == null;
    final kind = notificationKind(item['type']);
    final time = relativeTime(item['created_at']);
    final orderId = asString(item['order_id']);
    final meta = [if (orderId != null) orderRef(orderId), if (time.isNotEmpty) time].join(' · ');
    final rawTitle = asString(item['title'])?.trim();
    final title = rawTitle != null && rawTitle.isNotEmpty ? rawTitle : kind.title;
    final message = asString(item['message']) ?? '';
    final type = item['type'];
    final hint = opensSecureDevices(type)
        ? 'Opens Secure devices'
        : isStockAlert(type)
            ? 'Opens your stationery'
            : _isChatReply(type)
                ? 'Opens the chat'
                : isSupportUpdate(type)
                    ? 'Opens Help and support'
                    : orderId != null
                        ? 'Opens the order'
                        : isAppUpdate(type)
                            ? 'Opens the update'
                            : '$type'.startsWith('security.')
                                ? 'Opens your sign-in settings'
                                : null;
    final row = Pressable(
      semanticLabel: '${unread ? 'Unread. ' : ''}${title != null ? '$title. ' : ''}$message. $time',
      semanticHint: hint,
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed();
      },
      builder: (context, pressed) => ColoredBox(
        color: pressed ? p.surfaceSunken : p.surface,
        child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: EdgeInsets.fromLTRB(context.design.listRow.paddingX, 14, 0, 14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                IconTile(kind.icon, tone: kind.tone, size: _tile),
                const SizedBox(width: _gap),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: spaced([
                    // The title leads (bold while unread) and the message reads under it, the way order rows do.
                    if (title != null) PbText(title, variant: unread ? TextVariant.bodyStrong : TextVariant.body, maxLines: 2),
                    PbText(
                      message,
                      variant: title != null ? TextVariant.subhead : (unread ? TextVariant.bodyStrong : TextVariant.body),
                      tone: title != null ? TextTone.textSecondary : TextTone.text,
                    ),
                    if (meta.isNotEmpty) PbText(meta, variant: TextVariant.footnote, tone: TextTone.textTertiary, tabular: true, maxLines: 1),
                  ], 3)),
                ),
                SizedBox(
                  width: 12,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Center(
                      child: AnimatedScale(
                        scale: unread ? 1 : 0,
                        duration: Motion.of(context, const Duration(milliseconds: 180)),
                        curve: Motion.ease,
                        child: Container(width: 9, height: 9, decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle)),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
      ),
    );
    return SwipeActions(
      actions: [
        if (unread) SwipeAction(label: 'Read', tone: SwipeTone.accent, onPressed: onRead),
        SwipeAction(label: 'Clear', tone: SwipeTone.danger, onPressed: onClear),
      ],
      child: ColoredBox(
        color: p.surface,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: row),
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 2),
              child: PbIconButton(icon: LucideIcons.ellipsis, label: 'More for ${title ?? message}', size: 20, onPressed: () => onMenu(title ?? message)),
            ),
          ]),
          if (separator) Container(height: 0.6, margin: EdgeInsets.only(left: context.design.listRow.paddingX + _tile + _gap), color: p.border),
        ]),
      ),
    );
  }
}
