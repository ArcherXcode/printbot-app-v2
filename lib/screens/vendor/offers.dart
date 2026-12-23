import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../features/coupons/coupon_form_sheet.dart';
import '../../features/coupons/coupon_rows.dart';
import '../../features/orders/common.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/vendor_format.dart';

/// Account → Offers (expoPrintbotApp app/(private)/(more)/offers.tsx): a cobalt hero with "New offer" → the shop's
/// offers, live ones first, each with its status, what customers see, uses and the discount given. Tapping one offers
/// Edit, Pause or Resume, and Delete. The shop gives these discounts (backend docs/coupons.md).
class OffersScreen extends ConsumerWidget {
  const OffersScreen({super.key});

  void _edit(BuildContext context, Json? offer) {
    final container = ProviderScope.containerOf(context, listen: false);
    showCouponForm(
      context,
      coupon: offer,
      shopServices: myServicesProvider,
      save: (id, payload) async {
        final api = container.read(vendorApiProvider);
        final saved = id == null ? await api.createOffer(payload) : await api.updateOffer(id, payload);
        container.invalidate(myOffersProvider);
        return saved;
      },
    );
  }

  Future<void> _askDelete(BuildContext context, Json offer) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final ok = await confirmAction(
      context,
      title: 'Delete ${offer['code']}?',
      message: "Customers can't use it any more. Orders already placed with it keep their discount.",
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await container.read(vendorApiProvider).deleteOffer('${offer['id']}');
      container.invalidate(myOffersProvider);
      Toasts.success('${offer['code']} deleted');
    } catch (error) {
      toastApiError(error);
    }
  }

  Future<void> _pause(BuildContext context, Json offer) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final active = asBool(offer['is_active']) == true;
    try {
      await container.read(vendorApiProvider).updateOffer('${offer['id']}', {'is_active': !active});
      container.invalidate(myOffersProvider);
      Toasts.success(active ? '${offer['code']} paused' : '${offer['code']} is back on');
    } catch (error) {
      toastApiError(error);
    }
  }

  void _openActions(BuildContext context, Json offer) {
    final finished = offer['status'] == 'ended' || offer['status'] == 'used_up';
    showActionSheet(
      context,
      title: '${offer['code']}',
      message: asString(offer['summary']),
      options: [
        SheetOption('Edit', () => _edit(context, offer)),
        if (!finished) SheetOption(asBool(offer['is_active']) == true ? 'Pause' : 'Resume', () => _pause(context, offer)),
        SheetOption('Delete', () => _askDelete(context, offer), destructive: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(myOffersProvider);
    final offers = query.value ?? const <Json>[];
    final live = offers.where((offer) => offer['status'] == 'active').length;
    final loading = query.isLoading && !query.hasValue;

    final Widget body;
    if (loading) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 3, withLeading: true);
    } else if (query.hasError && !query.hasValue) {
      body = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Couldn't load your offers.",
        message: asApiError(query.error!).message,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(myOffersProvider),
      );
    } else if (offers.isEmpty) {
      body = EmptyState(
        key: const ValueKey('empty'),
        icon: LucideIcons.ticket_percent,
        title: 'No offers yet.',
        message: 'Give customers a reason to pick your shop: a % or ₹ off, for everyone or just their first order.',
        actionLabel: 'Create an offer',
        onAction: () => _edit(context, null),
      );
    } else {
      body = Column(key: const ValueKey('list'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        StaggeredIn(
          index: 0,
          child: ListSection(
            footer: 'Listed offers show on your shop page and at checkout; the others work only when a customer types the code. Changes apply to new orders.',
            children: [
              for (final (index, offer) in offers.indexed)
                CouponRow(key: ValueKey(offer['id']), coupon: offer, separator: index < offers.length - 1, onPressed: () => _openActions(context, offer)),
            ],
          ),
        ),
        StaggeredIn(
          index: 1,
          child: ListSection(
            footer: "Up to 20 offers that haven't ended. Customers use one code per order.",
            children: [ListRow(icon: LucideIcons.plus, iconTone: TileTone.brand, title: 'New offer', tint: true, onPressed: () => _edit(context, null))],
          ),
        ),
      ], 24));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Offers',
      onRefresh: () => ref.refresh(myOffersProvider.future).then<void>((_) {}, onError: (_) {}),
      brandHeader: BrandHero(
        icon: LucideIcons.ticket_percent,
        eyebrow: 'Your shop',
        title: 'Offers',
        subtitle: 'Discounts for your customers. You give them; they come off your price.',
        children: [
          BrandChipRow(children: [
            BrandChip(icon: LucideIcons.plus, label: 'New offer', onPressed: () => _edit(context, null)),
            if (live > 0) BrandChip(label: '${pluralize(live, 'offer')} running', tone: StatusTone.success),
          ]),
        ],
      ),
      children: [SmoothSwitcher(child: body)],
    );
  }
}
