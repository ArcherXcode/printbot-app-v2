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
import '../../features/coupons/coupon_form_sheet.dart';
import '../../features/coupons/coupon_rows.dart';

/// Admin → Coupons (expoPrintbotApp app/(private)/(tabs)/(admin-more)/coupons.tsx): PrintBot's coupons (PrintBot pays
/// the discount, at any shop) or shops' own offers, with the last 30 days' totals. PrintBot's can be created, changed,
/// paused and removed; a shop's offer only paused, resumed or removed. Every change is in the audit log.
class AdminCouponsScreen extends ConsumerStatefulWidget {
  const AdminCouponsScreen({super.key});

  @override
  ConsumerState<AdminCouponsScreen> createState() => _AdminCouponsScreenState();
}

class _AdminCouponsScreenState extends ConsumerState<AdminCouponsScreen> {
  static const _pageSize = 50;
  final _query = PagedQuery(pageSize: _pageSize);
  String _owner = 'platform';
  Json? _totals;

  @override
  void initState() {
    super.initState();
    _reload();
    ref.listenManual(adminRevisionProvider, (_, _) => _query.refresh());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _reload() {
    final api = ref.read(adminApiProvider);
    final owner = _owner;
    _query.setQuery(owner, (page, limit) async {
      final result = await api.coupons(page, limit, owner: owner);
      // The 30-day totals come with every page; the first page's are shown.
      if (page == 1 && owner == _owner) _totals = result.totals;
      return result.page;
    });
  }

  void _edit(Json? coupon) => showCouponForm(
        context,
        coupon: coupon,
        audience: CouponAudience.admin,
        save: (id, payload) => adminMutation(ref, (api) => id == null ? api.createCoupon(payload) : api.updateCoupon(id, payload)),
      );

  Future<void> _togglePause(Json coupon) async {
    final code = '${coupon['code']}';
    final active = asBool(coupon['is_active']) == true;
    try {
      await adminMutation(ref, (api) => api.updateCoupon('${coupon['id']}', {'is_active': !active}));
      Toasts.success(active ? '$code paused' : '$code is back on');
    } catch (error) {
      final mapped = asApiError(error);
      Toasts.error(mapped.title, description: mapped.message);
    }
  }

  Future<void> _askRemove(Json coupon) async {
    final code = '${coupon['code']}';
    final shopOffer = coupon['funded_by'] == 'shop';
    final ok = await confirmAction(
      context,
      title: 'Remove $code?',
      message:
          "${shopOffer ? "${asString(coupon['vendor_name']) ?? 'The shop'}'s customers" : 'Customers'} can't use it any more. Orders already placed with it keep their discount. This is recorded in the audit log.",
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await adminMutation(ref, (api) => api.deleteCoupon('${coupon['id']}'));
      Toasts.success('$code removed');
    } catch (error) {
      final mapped = asApiError(error);
      Toasts.error(mapped.title, description: mapped.message);
    }
  }

  void _openActions(Json coupon) {
    final status = coupon['status'];
    final finished = status == 'ended' || status == 'used_up';
    final shopOffer = coupon['funded_by'] == 'shop';
    final code = '${coupon['code']}';
    final vendor = asString(coupon['vendor_name']);
    final vendorId = asString(coupon['vendor_id']);
    showActionSheet(
      context,
      title: shopOffer && vendor != null ? '$code · $vendor' : code,
      message: asString(coupon['summary']),
      options: [
        if (!shopOffer) SheetOption('Edit', () => _edit(coupon)),
        if (!finished) SheetOption(asBool(coupon['is_active']) == true ? 'Pause' : 'Resume', () => _togglePause(coupon)),
        if (shopOffer && vendorId != null) SheetOption('Open shop', () => AdminNav.openShop(context, vendorId)),
        SheetOption('Remove', destructive: true, () => _askRemove(coupon)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = _owner == 'platform';
    final hero = BrandHero(
      icon: LucideIcons.ticket_percent,
      eyebrow: 'Platform',
      title: 'Coupons',
      subtitle: "PrintBot's coupons and shops' own offers.",
      children: [
        BrandChipRow(children: [BrandChip(icon: LucideIcons.plus, label: 'New PrintBot coupon', onPressed: () => _edit(null))]),
      ],
    );
    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final coupons = _query.items;
        final totals = _totals;
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.brand,
          title: 'Coupons',
          brandHeader: hero,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Whose coupons',
              segments: const [Segment('platform', 'PrintBot'), Segment('shop', 'Shops')],
              value: _owner,
              onChanged: (next) => setState(() {
                _owner = next;
                _reload();
              }),
            ),
            if (totals != null)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SectionTitle('Last 30 days'),
                StatGrid(columns: 3, stats: [
                  StatSpec(label: 'PrintBot paid', value: formatMoneyCompact(totals['platform_discount_30d']), icon: LucideIcons.indian_rupee),
                  StatSpec(label: 'Shops gave', value: formatMoneyCompact(totals['shop_discount_30d']), icon: LucideIcons.store, tone: TileTone.success),
                  StatSpec(label: 'Orders', value: '${totals['orders_30d'] ?? 0}', icon: LucideIcons.receipt_text, tone: TileTone.neutral),
                ]),
              ]),
            SmoothSwitcher(child: _body(coupons, platform)),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> coupons, bool platform) {
    if (_query.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 4, withLeading: true);
    if (_query.isError && coupons.isEmpty) {
      return EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Couldn't load coupons.",
        message: asApiError(_query.error!).message,
        actionLabel: 'Try again',
        onAction: _query.refresh,
      );
    }
    if (coupons.isEmpty) {
      return EmptyState(
        key: ValueKey('empty-$_owner'),
        icon: LucideIcons.ticket_percent,
        title: platform ? 'No PrintBot coupons yet.' : 'No shop offers yet.',
        message: platform ? 'PrintBot pays these discounts, at any shop.' : 'Shops create their own offers from their account.',
        actionLabel: platform ? 'Create a coupon' : null,
        onAction: platform ? () => _edit(null) : null,
      );
    }
    final more = _query.hasNextPage;
    return ListSection(
      key: ValueKey('list-$_owner'),
      header: platform ? 'PrintBot coupons' : 'Shop offers',
      footer: platform
          ? 'PrintBot pays these discounts: shops are paid as if the customer paid in full. Changes apply to new orders.'
          : 'Shops give these discounts and set them up themselves. You can pause or remove one.',
      children: [
        for (var index = 0; index < coupons.length; index++)
          StaggeredIn(
            key: ValueKey(coupons[index]['id']),
            index: index,
            child: CouponRow(coupon: coupons[index], showShop: !platform, format: formatMoneyFixed, separator: more || index < coupons.length - 1, onPressed: () => _openActions(coupons[index])),
          ),
        if (more)
          ListRow(
            title: _query.isFetchingNextPage ? 'Loading…' : 'Show more',
            tint: true,
            chevron: false,
            disabled: _query.isFetchingNextPage,
            onPressed: _query.loadMore,
          ),
      ],
    );
  }
}
