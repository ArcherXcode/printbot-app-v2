import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import '../../features/fees/fees.dart';
import '../../features/device/contact.dart';
import 'widgets/admin_rows.dart';
import 'widgets/reason_sheet.dart';

/// Shop detail (expoPrintbotApp app/(private)/admin-shop/[id].tsx, §6): business, contact, address, bank (masked),
/// GSTIN/PAN (masked, tap to show), stats, recent orders; actions by status: Approve / Reject (reason), Suspend
/// (reason), Reinstate (optional note), Approve after all.
class AdminShopScreen extends ConsumerStatefulWidget {
  const AdminShopScreen({super.key, required this.vendorId});
  final String vendorId;

  @override
  ConsumerState<AdminShopScreen> createState() => _AdminShopScreenState();
}

class _AdminShopScreenState extends ConsumerState<AdminShopScreen> {
  bool _revealTax = false;
  bool _approving = false;

  String get _id => widget.vendorId;

  Future<void> _approve(String name) async {
    final ok = await confirmAction(context, title: 'Approve $name?', message: 'The shop appears to customers and can take orders.', confirmLabel: 'Approve');
    if (!ok || !mounted) return;
    setState(() => _approving = true);
    try {
      await adminMutation(ref, (api) => api.approveShop(_id));
      Toasts.success('$name approved');
    } catch (error) {
      Toasts.error("Couldn't approve the shop", description: asApiError(error).message);
    } finally {
      if (mounted) setState(() => _approving = false);
    }
  }

  void _reject(String name) => showReasonSheet(
        context,
        title: 'Reject shop',
        consequence: "$name won't be able to take orders. The owner sees your reason.",
        confirmLabel: 'Reject shop',
        destructive: true,
        placeholder: 'e.g. GSTIN could not be verified',
        hint: 'The shop owner is told this reason.',
        onConfirm: (reason) => adminMutation(ref, (api) => api.rejectShop(_id, reason)),
      );

  void _suspend() => showReasonSheet(
        context,
        title: 'Suspend shop',
        consequence: "The shop is hidden from customers and can't accept, print or hand over orders. Orders it doesn't finish are cancelled and refunded at their deadline, and its payouts wait until it is reinstated.",
        confirmLabel: 'Suspend shop',
        hint: 'The shop owner is told this reason.',
        destructive: true,
        onConfirm: (reason) => adminMutation(ref, (api) => api.suspendShop(_id, reason)),
      );

  void _reinstate(String name) => showReasonSheet(
        context,
        title: 'Reinstate shop',
        consequence: '$name becomes active again and appears to customers.',
        confirmLabel: 'Reinstate shop',
        reasonRequired: false,
        onConfirm: (reason) => adminMutation(ref, (api) => api.reinstateShop(_id, reason.isEmpty ? null : reason)),
      );

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(adminShopProvider(_id));
    final shop = query.value;
    final status = '${shop?['status'] ?? ''}';
    final badge = shopBadge(status);
    final name = asString(shop?['business_legal_name']) ?? 'Shop';
    final city = asString(shop?['city']);
    final username = asString(shop?['username']);

    final Widget? footer = shop == null
        ? null
        : switch (status) {
            'pending' => BottomBar(children: [
                PbButton(label: 'Reject', size: ButtonSize.lg, variant: ButtonVariant.destructiveSecondary, onPressed: () => _reject(name)),
                PbButton(label: 'Approve', size: ButtonSize.lg, loading: _approving, onPressed: () => _approve(name)),
              ]),
            'approved' => BottomBar(children: [PbButton(label: 'Suspend shop', size: ButtonSize.lg, variant: ButtonVariant.destructiveSecondary, fullWidth: true, onPressed: _suspend)]),
            'suspended' => BottomBar(children: [PbButton(label: 'Reinstate shop', size: ButtonSize.lg, fullWidth: true, onPressed: () => _reinstate(name))]),
            'rejected' => BottomBar(children: [
                PbButton(label: 'Approve after all', size: ButtonSize.lg, variant: ButtonVariant.secondary, loading: _approving, fullWidth: true, onPressed: () => _approve(name)),
              ]),
            _ => null,
          };

    final subtitle = [?city, if (username != null) '@$username'].join(' · ');
    final hero = BrandHero(
      leading: shop != null ? Avatar(name: name, size: 52, tone: AvatarTone.onBrand) : null,
      icon: LucideIcons.store,
      eyebrow: 'Shop',
      title: name,
      subtitle: shop != null && subtitle.isNotEmpty ? subtitle : null,
      children: [
        if (shop != null)
          BrandChipRow(children: [
            AnimatedSwitcher(duration: Motion.of(context, const Duration(milliseconds: 200)), child: BrandChip(key: ValueKey(badge.label), label: badge.label, tone: badge.tone)),
          ]),
      ],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (query.failed || shop == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        icon: LucideIcons.store,
        title: "Couldn't load this shop.",
        message: query.error != null ? asApiError(query.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminShopProvider(_id)),
      );
    } else {
      body = KeyedSubtree(key: const ValueKey('content'), child: _content(context, shop, name));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: name,
      brandHeader: hero,
      footer: footer == null ? null : AnimatedSwitcher(duration: Motion.of(context, const Duration(milliseconds: 200)), child: KeyedSubtree(key: ValueKey(status), child: footer)),
      onRefresh: () async {
        ref.invalidate(adminShopProvider(_id));
        try {
          await ref.read(adminShopProvider(_id).future);
        } catch (_) {
          // The screen shows the error.
        }
      },
      children: [SmoothSwitcher(child: body)],
    );
  }

  Widget _content(BuildContext context, Json shop, String name) {
    final status = '${shop['status'] ?? ''}';
    final stats = asJson(shop['stats']);
    final turnaround = toFiniteNumber(stats['avg_turnaround_minutes']);
    final address = joinAddress([shop['address_line_1'], shop['address_line_2'], shop['city'], shop['state'], shop['pincode']]);
    final lat = toFiniteNumber(shop['latitude']);
    final lng = toFiniteNumber(shop['longitude']);
    final rawRatingCount = stats['rating_count'] ?? shop['rating_count'];
    final ratingCount = toFiniteNumber(rawRatingCount);
    final owner = shop['owner'] is Map ? asJson(shop['owner']) : null;
    final ownerId = asString(owner?['id']);
    final ownerName = personName(shop['first_name'], shop['last_name'], asString(owner?['username']) ?? shop['username']);
    final gstin = asString(shop['gstin']);
    final pan = asString(shop['pan_number']);
    final opening = asString(shop['opening_time']);
    final closing = asString(shop['closing_time']);
    final phone = asString(shop['phone_contact']);
    final email = asString(shop['email_contact']);
    final masked = asString(shop['bank_account_number_masked']);
    final recent = asJsonList(shop['recent_orders']);
    final gmv = stats['gmv_30d'] ?? 0;
    final refunds = toFiniteNumber(stats['refunds_30d']);
    String clip(String time) => time.length > 5 ? time.substring(0, 5) : time;
    var stagger = 0;
    Widget enter(Widget child) => StaggeredIn(index: stagger++, child: child);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      AdminFactsCard(facts: [
        HeaderFact('Joined', formatAdminDateTime(shop['created_at'])?.split(',').first ?? '—'),
        HeaderFact('Rating', ratingCount != null && ratingCount != 0 ? '${(toFiniteNumber(stats['rating'] ?? shop['rating']) ?? 0).toStringAsFixed(1)} (${jsNumber(ratingCount)})' : 'No reviews yet'),
        HeaderFact('All-time orders', '${stats['orders_total'] ?? shop['total_orders'] ?? 0}'),
      ]),
      if (status == 'rejected' && asString(shop['rejection_reason']) != null) PbBanner(inset: true, tone: BannerTone.danger, title: 'Rejected', text: asString(shop['rejection_reason'])!),
      if (status == 'suspended')
        PbBanner(inset: true, tone: BannerTone.danger, title: 'Suspended', text: asString(shop['suspended_reason']) ?? 'Hidden from customers. Orders it doesn\'t finish are refunded at their deadline.'),
      if (status == 'pending') const PbBanner(inset: true, tone: BannerTone.warning, text: 'Check the GSTIN, PAN and bank details against the documents before approving.'),
      if (status != 'pending')
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionTitle('Last 30 days'),
          StatGrid(stats: [
            StatSpec(label: 'Orders', value: '${stats['orders_30d'] ?? 0}', icon: LucideIcons.receipt_text),
            StatSpec(
              label: 'GMV',
              value: formatMoneyCompact(gmv),
              // Half-width cards fit ₹1.20L-style values; the exact amount goes underneath.
              delta: formatMoneyCompact(gmv) != formatMoneyFixed(gmv) ? formatMoneyFixed(gmv) : null,
              icon: LucideIcons.indian_rupee,
              tone: TileTone.success,
            ),
            StatSpec(label: 'Refunds', value: '${stats['refunds_30d'] ?? 0}', icon: LucideIcons.rotate_ccw, tone: refunds != null && refunds != 0 ? TileTone.warning : TileTone.neutral),
            StatSpec(
              label: 'Average turnaround',
              value: turnaround != null ? '${turnaround.round()} min' : '—',
              delta: turnaround != null ? null : 'Not known yet',
              icon: LucideIcons.timer,
              tone: TileTone.neutral,
            ),
          ]),
        ]),
      enter(ListSection(header: 'Business', children: [
        ListRow(title: 'Legal name', value: '${shop['business_legal_name'] ?? ''}'),
        ListRow(
          title: 'GSTIN',
          value: (_revealTax ? gstin : maskTail(gstin)) ?? 'Not provided',
          monoValue: true,
          chevron: false,
          onPressed: gstin != null ? () => setState(() => _revealTax = !_revealTax) : null,
          semanticHint: _revealTax ? 'Hides the full number' : 'Shows the full number',
        ),
        ListRow(
          title: 'PAN',
          value: (_revealTax ? pan : maskTail(pan)) ?? 'Not provided',
          monoValue: true,
          chevron: false,
          onPressed: pan != null ? () => setState(() => _revealTax = !_revealTax) : null,
        ),
        ListRow(
          title: 'Hours',
          value: opening == null || closing == null ? 'Not set' : (clip(opening) == clip(closing) ? 'All day' : '${clip(opening)}–${clip(closing)}'),
        ),
        ListRow(title: 'Open for orders', value: asBool(shop['is_open']) == true ? 'Yes' : 'No'),
      ])),
      enter(ListSection(header: 'Contact', children: [
        // Every contact row has its icon, so the titles line up in one column.
        ListRow(
          icon: LucideIcons.user_round,
          title: 'Owner',
          value: ownerName,
          onPressed: ownerId != null ? () => AdminNav.openCustomer(context, ownerId) : null,
          semanticHint: ownerId != null ? "Opens the owner's account" : null,
        ),
        if (asString(owner?['status']) != null)
          ListRow(icon: LucideIcons.user_round_check, title: 'Owner account', trailing: Builder(builder: (context) {
            final spec = accountBadge(owner!['status']);
            return Pill(label: spec.label, tone: spec.tone);
          })),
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
        if (address.isNotEmpty)
          ListRow(
            icon: LucideIcons.map_pin,
            title: 'Address',
            subtitle: address,
            onPressed: lat != null && lng != null ? () => openDirections(lat, lng, name) : null,
            semanticHint: 'Opens the location in Maps',
          ),
      ])),
      enter(ListSection(header: 'Bank account', flat: true, footer: 'Full account numbers are never shown in the app.', children: [
        ListRow(title: 'Account holder', value: asString(shop['bank_account_holder_name']) ?? 'Not provided'),
        ListRow(title: 'Account', value: masked != null ? '••••${masked.substring(masked.length > 4 ? masked.length - 4 : 0)}' : 'Not provided', monoValue: true),
        ListRow(title: 'IFSC', value: asString(shop['bank_ifsc_code']) ?? 'Not provided', monoValue: true),
        if (shop['settlement_period'] != null && '${shop['settlement_period']}'.isNotEmpty && '${shop['settlement_period']}' != '0')
          ListRow(title: 'Payout cycle', value: cycleLabel(shop['settlement_period'])),
      ])),
      if (recent.isNotEmpty)
        enter(ListSection(header: 'Recent orders', children: [
          for (var i = 0; i < recent.length && i < 10; i++)
            AdminOrderRow(order: recent[i], showShop: false, separator: i < (recent.length < 10 ? recent.length : 10) - 1, onPressed: () => AdminNav.openOrder(context, '${recent[i]['id']}')),
        ])),
      enter(ListSection(children: [
        ListRow(
          icon: LucideIcons.receipt_text,
          iconTone: TileTone.brand,
          title: 'All orders from this shop',
          tint: true,
          onPressed: () => openAdminTab(context, ref, '/all-orders', {'vendor_id': _id, 'vendor_name': name}),
        ),
      ])),
    ], 24));
  }
}
