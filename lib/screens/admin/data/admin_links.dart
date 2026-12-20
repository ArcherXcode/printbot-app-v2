/// Admin navigation (expoPrintbotApp lib/navigation/adminLinks.ts).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Detail screens live in a stack above the tabs (`/admin-*`), so their bottom actions sit on the safe area and
/// details can open other details (order → customer → order).
abstract final class AdminNav {
  static void openOrder(BuildContext context, String id) => context.push('/admin-order/${Uri.encodeComponent(id)}');
  static void openShop(BuildContext context, String id) => context.push('/admin-shop/${Uri.encodeComponent(id)}');
  static void openCustomer(BuildContext context, String id) => context.push('/admin-customer/${Uri.encodeComponent(id)}');
  static void openTicket(BuildContext context, String id) => context.push('/admin-ticket/${Uri.encodeComponent(id)}');
}

/// A jump to an admin tab with a filter ("Needs attention" rows, "All orders from this shop"). The tab keeps whatever
/// filter was picked since, so every jump carries a new stamp and the tab applies it again (RN `at`).
class AdminLink {
  const AdminLink(this.path, this.params, this.at);
  final String path;
  final Map<String, String> params;
  final int at;
}

final adminLinkProvider = NotifierProvider<AdminLinks, AdminLink?>(AdminLinks.new);

class AdminLinks extends Notifier<AdminLink?> {
  @override
  AdminLink? build() => null;

  void open(String path, Map<String, String> params) => state = AdminLink(path, params, DateTime.now().microsecondsSinceEpoch);

  /// Forgets the link stamped [at] once a tab has applied it.
  void clear(int at) {
    if (state?.at == at) state = null;
  }
}

/// Opens the admin tab at [path] (`/shops`, `/all-orders`, `/money`, `/more/tickets` …) with [params] applied.
void openAdminTab(BuildContext context, WidgetRef ref, String path, [Map<String, String> params = const {}]) {
  ref.read(adminLinkProvider.notifier).open(path, params);
  context.go(path);
}

/// For a tab screen: applies a waiting link at start and every new one for [path] while it's mounted.
mixin AdminLinkTarget<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  String get linkPath;

  /// Applies the link's filters to the state (called inside `setState` once the screen is built).
  void applyLink(Map<String, String> params);

  int? _appliedAt;

  /// Call from `initState`, before the first load.
  void listenForLinks() {
    final waiting = ref.read(adminLinkProvider);
    if (waiting != null && waiting.path == linkPath) {
      applyLink(waiting.params);
      _consume(waiting);
    }
    ref.listenManual<AdminLink?>(adminLinkProvider, (previous, next) {
      if (next == null || next.path != linkPath || next.at == _appliedAt || !mounted) return;
      setState(() => applyLink(next.params));
      _consume(next);
    });
  }

  void _consume(AdminLink link) {
    _appliedAt = link.at;
    final links = ref.read(adminLinkProvider.notifier);
    // Not while the tree builds or the provider notifies.
    Future.microtask(() => links.clear(link.at));
  }
}
