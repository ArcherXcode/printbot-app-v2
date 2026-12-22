import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'data/paged_query.dart';
import 'widgets/admin_rows.dart';

const _targetLabels = {'vendor': 'Shop', 'user': 'Customer', 'order': 'Order', 'refund': 'Refund', 'settlement': 'Payout', 'settings': 'Shop fees', 'coupon': 'Coupon'};
const _targetIcons = {
  'vendor': LucideIcons.store,
  'user': LucideIcons.user_round,
  'order': LucideIcons.receipt_text,
  'refund': LucideIcons.rotate_ccw,
  'settlement': LucideIcons.landmark,
  'settings': LucideIcons.percent,
  'coupon': LucideIcons.ticket_percent,
};
const moneyTargets = ['order', 'refund', 'settlement', 'settings', 'coupon'];

/// Money entries to look for at a time (about a screenful): they're picked out of the pages of all entries.
const _moneyBatch = 10;

/// Coupons are named by their code (in the entry's details), not their id.
String? auditCouponCode(Json entry) {
  var details = entry['details'];
  if (details is String) {
    try {
      details = jsonDecode(details);
    } catch (_) {
      details = null;
    }
  }
  final code = details is Map ? details['code'] : null;
  return code is String && code.isNotEmpty ? code : null;
}

/// Tile tint by what the action did, so restricting actions stand out when scanning (§2.2).
TileTone auditActionTone(Object? action) {
  final verb = '${action ?? ''}'.split('.').last;
  if (const ['approve', 'reinstate', 'mark_paid'].contains(verb)) return TileTone.success;
  if (const ['reject', 'suspend', 'decline', 'delete'].contains(verb)) return TileTone.danger;
  if (const ['refund', 'retry'].contains(verb)) return TileTone.warning;
  return TileTone.neutral;
}

/// "Order #A1B2C3" / "Shop …4f2a91" / "Coupon SAVE20" / "Shop fees" (settings have one fixed id).
String auditTarget(Json entry) {
  final type = '${entry['target_type'] ?? ''}';
  final id = '${entry['target_id'] ?? ''}';
  final label = _targetLabels[type] ?? type;
  String tail() => '…${id.substring(id.length > 6 ? id.length - 6 : 0)}';
  final ref = switch (type) {
    'order' => orderRef(id),
    'settings' => null,
    'coupon' => auditCouponCode(entry) ?? tail(),
    _ => tail(),
  };
  return [label, ?ref].where((part) => part.isNotEmpty).join(' ');
}

/// Audit log (expoPrintbotApp app/(private)/(tabs)/(admin-more)/audit.tsx, §6): time, admin, action, target, reason.
/// Every admin action writes here; tapping a shop, customer or order entry opens it.
class AdminAuditScreen extends ConsumerStatefulWidget {
  const AdminAuditScreen({super.key});

  @override
  ConsumerState<AdminAuditScreen> createState() => _AdminAuditScreenState();
}

class _AdminAuditScreenState extends ConsumerState<AdminAuditScreen> {
  final _scroll = ScrollController();
  final _query = PagedQuery(pageSize: AdminApi.pageSize);
  String _filter = 'all';
  int _wanted = _moneyBatch;

  List<Json> get _entries {
    final all = _query.items;
    return _filter == 'money' ? all.where((entry) => moneyTargets.contains('${entry['target_type']}')).toList() : all;
  }

  /// "Money" is several target types and the API filters by one, so keep loading pages until there are enough.
  bool get _searching => _filter == 'money' && _entries.length < _wanted && _query.hasNextPage && !_query.isError;

  @override
  void initState() {
    super.initState();
    _reload();
    attachLoadMore(_scroll, _onEndReached);
    _query.addListener(() {
      if (_searching && !_query.isFetching) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _query.loadMore());
      } else if (_filter != 'money') {
        loadMoreIfShort(_scroll, _query.loadMore);
      }
    });
    ref.listenManual(adminRevisionProvider, (_, _) => _query.refresh());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _reload() {
    final api = ref.read(adminApiProvider);
    final target = switch (_filter) { 'vendor' => 'vendor', 'user' => 'user', _ => null };
    _query.setQuery(target ?? '', (page, limit) => api.audit(page, limit, targetType: target));
    if (_searching && !_query.isFetching) _query.loadMore();
  }

  void _onEndReached() {
    if (_filter == 'money') {
      final wanted = _entries.length + _moneyBatch;
      if (wanted != _wanted) setState(() => _wanted = wanted);
      if (_searching && !_query.isFetching) _query.loadMore();
    } else {
      _query.loadMore();
    }
  }

  void _open(Json entry) {
    final id = '${entry['target_id']}';
    switch (entry['target_type']) {
      case 'vendor':
        AdminNav.openShop(context, id);
      case 'user':
        AdminNav.openCustomer(context, id);
      case 'order':
        AdminNav.openOrder(context, id);
    }
  }

  @override
  Widget build(BuildContext context) {
    const hero = BrandHero(icon: LucideIcons.scroll_text, eyebrow: 'Platform', title: 'Audit log', subtitle: 'Every admin action, newest first. Tap one to open what it changed.');
    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final entries = _entries;
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.brand,
          title: 'Audit log',
          brandHeader: hero,
          controller: _scroll,
          gap: 12,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Target',
              segments: const [Segment('all', 'All'), Segment('vendor', 'Shops'), Segment('user', 'Customers'), Segment('money', 'Money')],
              value: _filter,
              onChanged: (next) => setState(() {
                _filter = next;
                _wanted = _moneyBatch;
                _reload();
              }),
            ),
            SmoothSwitcher(child: _body(entries)),
            ListFooter(loading: _query.isFetchingNextPage || (_searching && entries.isNotEmpty)),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> entries) {
    if (_query.isLoading || (entries.isEmpty && (_searching || _query.isFetching))) {
      return const SkeletonRows(key: ValueKey('loading'), count: 8, withLeading: true);
    }
    if (entries.isEmpty) {
      if (_query.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load the audit log.",
          message: asApiError(_query.error!).message,
          actionLabel: 'Try again',
          onAction: _query.refresh,
        );
      }
      return EmptyState(key: ValueKey('empty-$_filter'), icon: LucideIcons.scroll_text, title: _filter == 'money' ? 'No money actions recorded yet.' : 'No admin actions recorded yet.');
    }
    return ListSection(key: ValueKey('list-$_filter'), children: [
      for (var index = 0; index < entries.length; index++)
        StaggeredIn(
          key: ValueKey(entries[index]['id']),
          index: index,
          child: Builder(builder: (context) {
            final entry = entries[index];
            final type = '${entry['target_type']}';
            final reason = asString(entry['reason']);
            final navigable = const ['vendor', 'user', 'order'].contains(type);
            return ListRow(
              icon: _targetIcons[type] ?? LucideIcons.scroll_text,
              iconTone: auditActionTone(entry['action']),
              title: auditActionLabel(entry['action']),
              subtitle: '${auditTarget(entry)} · by ${asString(entry['admin_username']) ?? 'admin'}',
              detail: [if (reason != null) '“$reason”', ?formatAdminDateTime(entry['created_at'])].join('\n'),
              onPressed: navigable ? () => _open(entry) : null,
              separator: index < entries.length - 1,
            );
          }),
        ),
    ]);
  }
}
