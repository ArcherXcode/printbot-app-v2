import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:quick_actions/quick_actions.dart';

import 'api/json.dart';
import '../data/status.dart';
import '../features/discovery/discovery_data.dart';
import 'auth/jwt.dart';
import 'auth/session.dart';
import 'order_link.dart';

/// Home-screen shortcuts, the long press on the app icon (expoPrintbotApp lib/quick-actions.ts). Four per role, most
/// useful first. Android shows the title only (as expo-quick-actions does); icons are the Expo app's adaptive
/// `shortcut_<id>` resources (android/app/src/main/res/mipmap-*). On iOS the subtitle shows under the title.
enum ShortcutId { pickup, print, orders, search, help, verify, board, earnings, overview, allOrders, shops, tickets }

extension on ShortcutId {
  /// The id and resource name the Expo app uses (`all_orders`, not `allOrders`).
  String get key => this == ShortcutId.allOrders ? 'all_orders' : name;
}

const _titles = <ShortcutId, (String, String?)>{
  ShortcutId.pickup: ('Pickup code', null),
  ShortcutId.print: ('New order', 'Print documents or photos'),
  ShortcutId.orders: ('My orders', 'Track and collect'),
  ShortcutId.search: ('Search shops', null),
  ShortcutId.help: ('Get help', 'Orders, payments and refunds'),
  ShortcutId.verify: ('Verify code', 'Hand over a ready order'),
  ShortcutId.board: ('New orders', 'Accept and start printing'),
  ShortcutId.earnings: ('Earnings', 'Sales and payouts'),
  ShortcutId.overview: ('Overview', 'Today across PrintBot'),
  ShortcutId.allOrders: ('All orders', null),
  ShortcutId.shops: ('Shops', null),
  ShortcutId.tickets: ('Tickets', 'Support requests'),
};

/// SF Symbols for iOS, as the Expo app's.
const _symbols = <ShortcutId, String>{
  ShortcutId.pickup: 'ticket',
  ShortcutId.print: 'printer',
  ShortcutId.orders: 'shippingbox',
  ShortcutId.search: 'magnifyingglass',
  ShortcutId.help: 'lifepreserver',
  ShortcutId.verify: 'key',
  ShortcutId.board: 'tray',
  ShortcutId.earnings: 'chart.bar',
  ShortcutId.overview: 'square.grid.2x2',
  ShortcutId.allOrders: 'list.bullet.rectangle',
  ShortcutId.shops: 'storefront',
  ShortcutId.tickets: 'questionmark.bubble',
};

typedef ReadyOrder = ({String id, String shop});

/// A shortcut's `type` carries the order for "Pickup code" (`pickup:<orderId>`); quick_actions has no params.
ShortcutItem _item(ShortcutId id, {String? subtitle, String? orderId}) {
  final (title, defaultSubtitle) = _titles[id]!;
  return ShortcutItem(
    type: orderId == null ? id.key : '${id.key}:$orderId',
    localizedTitle: title,
    localizedSubtitle: subtitle ?? defaultSubtitle,
    icon: defaultTargetPlatform == TargetPlatform.iOS ? _symbols[id] : 'shortcut_${id.key}',
  );
}

/// The menu for a signed-in role (none when signed out: every shortcut needs an account).
List<ShortcutItem> shortcutsFor(Role? role, ReadyOrder? readyOrder) => switch (role) {
      Role.user => readyOrder != null
          ? [
              _item(ShortcutId.pickup, subtitle: '${readyOrder.shop} · ready to collect', orderId: readyOrder.id),
              _item(ShortcutId.print),
              _item(ShortcutId.orders),
              _item(ShortcutId.search),
            ]
          : [_item(ShortcutId.print), _item(ShortcutId.orders), _item(ShortcutId.help), _item(ShortcutId.search)],
      Role.vendor => [_item(ShortcutId.verify), _item(ShortcutId.board), _item(ShortcutId.earnings), _item(ShortcutId.help)],
      Role.admin => [_item(ShortcutId.overview), _item(ShortcutId.allOrders), _item(ShortcutId.shops), _item(ShortcutId.tickets)],
      null => const [],
    };

const _roleShortcuts = <Role, Set<ShortcutId>>{
  Role.user: {ShortcutId.pickup, ShortcutId.print, ShortcutId.orders, ShortcutId.search, ShortcutId.help},
  Role.vendor: {ShortcutId.verify, ShortcutId.board, ShortcutId.earnings, ShortcutId.help},
  Role.admin: {ShortcutId.overview, ShortcutId.allOrders, ShortcutId.shops, ShortcutId.tickets},
};

/// Where a shortcut leads.
sealed class ShortcutTarget {
  const ShortcutTarget();
}

/// A tab (or a screen inside one): `go`, so it switches tab instead of stacking a second set of tabs.
class TabTarget extends ShortcutTarget {
  const TabTarget(this.path);
  final String path;
}

/// A screen above the tabs: `push`.
class PushTarget extends ShortcutTarget {
  const PushTarget(this.path);
  final String path;
}

/// An order, for OrderLinkOpener (lib/core/order_link.dart).
class OrderTarget extends ShortcutTarget {
  const OrderTarget(this.orderId);
  final String orderId;
}

/// Where a shortcut leads for [role] (Expo `shortcutTarget`); null for a shortcut that isn't this role's (a menu left
/// over from another account).
ShortcutTarget? shortcutTarget(String type, Role role) {
  final separator = type.indexOf(':');
  final key = separator < 0 ? type : type.substring(0, separator);
  final param = separator < 0 ? null : type.substring(separator + 1);
  final id = ShortcutId.values.where((value) => value.key == key).firstOrNull;
  if (id == null || !_roleShortcuts[role]!.contains(id)) return null;
  return switch (id) {
    ShortcutId.pickup => param != null && param.isNotEmpty ? OrderTarget(param) : const TabTarget('/orders'),
    ShortcutId.print => const TabTarget('/home'),
    ShortcutId.board => const TabTarget('/board'),
    ShortcutId.orders => const TabTarget('/orders'),
    ShortcutId.search => const TabTarget('/home?focus=search'),
    ShortcutId.verify => const TabTarget('/board?verify=1'),
    ShortcutId.help => const PushTarget('/support'),
    ShortcutId.earnings => const TabTarget('/earnings'),
    ShortcutId.overview => const TabTarget('/overview'),
    ShortcutId.allOrders => const TabTarget('/all-orders'),
    ShortcutId.shops => const TabTarget('/shops'),
    ShortcutId.tickets => const TabTarget('/more/tickets'),
  };
}

/// The platform side, swappable in tests.
@visibleForTesting
QuickActionsPlatformBridge quickActionsBridge = const _PluginBridge();

abstract class QuickActionsPlatformBridge {
  const QuickActionsPlatformBridge();
  void initialize(void Function(String type) handler);
  Future<void> setItems(List<ShortcutItem> items);
}

class _PluginBridge extends QuickActionsPlatformBridge {
  const _PluginBridge();
  static const _plugin = QuickActions();

  @override
  void initialize(void Function(String type) handler) => _plugin.initialize(handler);

  @override
  Future<void> setItems(List<ShortcutItem> items) => items.isEmpty ? _plugin.clearShortcutItems() : _plugin.setShortcutItems(items);
}

/// Keeps the menu in step with the signed-in role, offers "Pickup code" while a customer's order is ready to collect,
/// and opens a used shortcut once someone is signed in and unlocked (expoPrintbotApp components/HomeScreenShortcuts.tsx).
/// Put once at the root of the app.
class HomeScreenShortcuts extends ConsumerStatefulWidget {
  const HomeScreenShortcuts({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<HomeScreenShortcuts> createState() => _HomeScreenShortcutsState();
}

class _HomeScreenShortcutsState extends ConsumerState<HomeScreenShortcuts> {
  static bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  String? _pending;
  String? _lastMenu;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Also delivers the shortcut that launched the app.
    if (_supported) {
      quickActionsBridge.initialize((type) {
        if (!mounted) return;
        _pending = type;
        _maybeOpen();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _maybeOpen() {
    final type = _pending;
    final session = ref.read(sessionProvider);
    if (type == null || session.status != SessionStatus.signedIn || session.role == null) return;
    _timer?.cancel();
    // Let the launch redirect settle before navigating on top of it.
    _timer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || _pending != type) return;
      _pending = null;
      final role = ref.read(sessionProvider).role;
      if (role == null) return;
      switch (shortcutTarget(type, role)) {
        case OrderTarget(:final orderId):
          ref.read(orderLinkProvider.notifier).set(orderId);
        case TabTarget(:final path):
          widget.router.go(path);
        case PushTarget(:final path):
          widget.router.push(path);
        case null:
          break;
      }
    });
  }

  void _syncMenu(Role? role, ReadyOrder? ready) {
    final items = shortcutsFor(role, ready);
    final signature = items.map((item) => '${item.type}|${item.localizedSubtitle}').join(',');
    if (signature == _lastMenu) return;
    _lastMenu = signature;
    quickActionsBridge.setItems(items).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    ref.listen(sessionProvider.select((s) => s.status), (_, _) => _maybeOpen());
    if (_supported) {
      // Locked or restoring sessions keep their menu (it belongs to the same account); signing out clears it.
      if (session.status == SessionStatus.signedIn) {
        ReadyOrder? ready;
        if (session.role == Role.user) {
          // The Shops tab's own query, so this costs no extra request there.
          final orders = ref.watch(activeOrdersPreviewProvider).value ?? const <Json>[];
          final order = orders.where((order) => normalizeStatus(order['status']) == 'READY').firstOrNull;
          if (order != null) {
            final shop = asString(order['vendor_name'])?.trim();
            ready = (id: asString(order['id']) ?? '', shop: shop == null || shop.isEmpty ? 'Your order' : shop);
            if (ready.id.isEmpty) ready = null;
          }
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncMenu(session.role, ready));
      } else if (session.status == SessionStatus.signedOut) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncMenu(null, null));
      }
    }
    return widget.child;
  }
}
