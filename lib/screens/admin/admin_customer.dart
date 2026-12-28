import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../ui/ui.dart';
import '../../features/device/contact.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'widgets/admin_rows.dart';
import 'widgets/reason_sheet.dart';

/// Customer detail (expoPrintbotApp app/(private)/admin-customer/[id].tsx, §6): profile, stats, recent orders and
/// payments; Suspend (reason, signs them out everywhere) / Reinstate (optional note). Your own account has no action.
class AdminCustomerScreen extends ConsumerWidget {
  const AdminCustomerScreen({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(adminCustomerProvider(userId));
    final data = query.value;
    final user = data?['user'] is Map ? asJson(data!['user']) : null;
    final myId = ref.watch(sessionProvider.select((session) => session.userId));
    final name = user != null ? personName(user['first_name'], user['last_name'], user['username']) : 'Customer';
    final suspended = '${user?['status'] ?? 'active'}' == 'suspended';
    final isMe = myId != null && myId == userId;
    final username = asString(user?['username']);

    void suspend() => showReasonSheet(
          context,
          title: 'Suspend account',
          consequence: "$name is signed out everywhere and can't sign in until reinstated. Open orders stay as they are. If they own a shop, it goes offline too.",
          confirmLabel: 'Suspend account',
          destructive: true,
          onConfirm: (reason) => adminMutation(ref, (api) => api.suspendCustomer(userId, reason)),
        );

    void reinstate() => showReasonSheet(
          context,
          title: 'Reinstate account',
          consequence: '$name can sign in and order again.',
          confirmLabel: 'Reinstate account',
          reasonRequired: false,
          onConfirm: (reason) => adminMutation(ref, (api) => api.reinstateCustomer(userId, reason.isEmpty ? null : reason)),
        );

    final hero = BrandHero(
      leading: user != null ? Avatar(name: name, size: 52, tone: AvatarTone.onBrand) : null,
      icon: LucideIcons.user_round,
      eyebrow: 'Customer',
      title: name,
      subtitle: username != null ? '@$username' : null,
      children: [
        if (user != null)
          BrandChipRow(children: [
            AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              child: BrandChip(key: ValueKey(user['status']), label: accountBadge(user['status']).label, tone: accountBadge(user['status']).tone),
            ),
          ]),
      ],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (query.failed || user == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        icon: LucideIcons.user_round,
        title: "Couldn't load this customer.",
        message: query.error != null ? asApiError(query.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminCustomerProvider(userId)),
      );
    } else {
      body = KeyedSubtree(key: const ValueKey('content'), child: _CustomerContent(userId: userId, data: data!, user: user, name: name, suspended: suspended));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: name,
      brandHeader: hero,
      onRefresh: () async {
        ref.invalidate(adminCustomerProvider(userId));
        try {
          await ref.read(adminCustomerProvider(userId).future);
        } catch (_) {
          // The screen shows the error.
        }
      },
      footer: user != null && !isMe
          ? AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              child: BottomBar(
                key: ValueKey(suspended),
                children: [
                  suspended
                      ? PbButton(label: 'Reinstate account', size: ButtonSize.lg, fullWidth: true, onPressed: reinstate)
                      : PbButton(label: 'Suspend account', size: ButtonSize.lg, variant: ButtonVariant.destructiveSecondary, fullWidth: true, onPressed: suspend),
                ],
              ),
            )
          : null,
      children: [SmoothSwitcher(child: body)],
    );
  }
}

class _CustomerContent extends ConsumerWidget {
  const _CustomerContent({required this.userId, required this.data, required this.user, required this.name, required this.suspended});
  final String userId, name;
  final Json data, user;
  final bool suspended;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = asJson(data['stats']);
    final orders = asJsonList(data['recent_orders']);
    final payments = asJsonList(data['recent_payments']);
    final phone = asString(user['phone']);
    final email = asString(user['email']);
    final address = joinAddress([user['address'], user['city'], user['state'], user['pincode']]);
    final twoFactor = asString(user['two_factor_method']);
    final refunds = toFiniteNumber(stats['refunds']);
    // Half-width stat cards fit ₹1.20L-style values; the exact amount goes underneath when it differs.
    String? exact(Object value) => formatMoneyCompact(value) != formatMoneyFixed(value) ? formatMoneyFixed(value) : null;
    final spent = stats['spent'] ?? 0;
    final refunded = stats['refunded_amount'] ?? 0;
    var stagger = 0;
    Widget enter(Widget child) => StaggeredIn(index: stagger++, child: child);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      AdminFactsCard(facts: [
        HeaderFact('Joined', formatAdminDateTime(user['created_at'])?.split(',').first ?? '—'),
        HeaderFact('Last sign-in', formatAdminDateTime(user['last_login_at']) ?? 'Never'),
      ]),
      if (suspended) PbBanner(inset: true, tone: BannerTone.danger, title: 'Suspended', text: asString(user['suspended_reason']) ?? "This customer can't sign in."),
      StatGrid(stats: [
        StatSpec(label: 'Orders', value: '${stats['orders'] ?? 0}', icon: LucideIcons.receipt_text),
        StatSpec(label: 'Spent', value: formatMoneyCompact(spent), delta: exact(spent), icon: LucideIcons.indian_rupee, tone: TileTone.success),
        StatSpec(label: 'Refunds', value: '${stats['refunds'] ?? 0}', icon: LucideIcons.rotate_ccw, tone: refunds != null && refunds != 0 ? TileTone.warning : TileTone.neutral),
        StatSpec(label: 'Refunded', value: formatMoneyCompact(refunded), delta: exact(refunded), icon: LucideIcons.wallet, tone: TileTone.neutral),
      ]),
      enter(ListSection(header: 'Profile', children: [
        if (phone != null) ListRow(icon: LucideIcons.phone, title: 'Phone', value: phone, linkValue: true, chevron: false, onPressed: () => callPhone(phone)),
        if (email != null)
          ListRow(
            icon: LucideIcons.mail,
            title: 'Email',
            value: email,
            linkValue: true,
            chevron: false,
            onPressed: () async {
              final opened = await sendEmail(email);
              if (!opened && context.mounted) await notify(context, 'No mail app', email);
            },
          ),
        if (address.isNotEmpty) ListRow(icon: LucideIcons.map_pin, title: 'Address', subtitle: address),
        ListRow(icon: LucideIcons.shield_check, title: 'Two-step verification', value: twoFactor != null ? twoFactor.replaceAll('_', ' ') : 'Off'),
      ])),
      enter(ListSection(header: 'Recent orders', footer: orders.isEmpty ? 'No orders yet.' : null, children: [
        for (var i = 0; i < orders.length; i++)
          AdminOrderRow(order: orders[i], separator: true, onPressed: () => AdminNav.openOrder(context, '${orders[i]['id']}')),
        if (orders.isNotEmpty)
          ListRow(
            icon: LucideIcons.receipt_text,
            iconTone: TileTone.brand,
            title: 'All orders from this customer',
            tint: true,
            onPressed: () => openAdminTab(context, ref, '/all-orders', {'user_id': userId, 'user_name': name}),
          ),
      ])),
      if (payments.isNotEmpty)
        enter(ListSection(header: 'Recent payments', children: [
          for (final payment in payments)
            Builder(builder: (context) {
              final badge = paymentBadge(payment['status']);
              final orderId = asString(payment['order_id']);
              return ListRow(
                icon: LucideIcons.credit_card,
                iconTone: tileToneOf(badge.tone),
                title: formatMoneyFixed(payment['amount']),
                subtitle: [if (orderId != null) orderRef(orderId), ?(asString(payment['razorpay_payment_id']) ?? asString(payment['razorpay_id']))].join(' · '),
                detail: formatAdminShort(payment['paid_at'] ?? payment['created_at']),
                trailing: Pill(label: badge.label, tone: badge.tone),
                onPressed: orderId != null ? () => AdminNav.openOrder(context, orderId) : null,
              );
            }),
        ])),
    ], 24));
  }
}
