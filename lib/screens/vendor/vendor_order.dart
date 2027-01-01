import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/invoices.dart';
import '../../ui/ui.dart';
import 'data/shop_files.dart' show shopCanOpenFiles;
import 'data/vendor_api.dart';
import 'labels/label.dart' show spacedCode;
import 'labels/label_printing.dart';
import 'logic/board_logic.dart';
import 'order_file.dart' show checkBeforeAcceptNote, printOnComputerNote;
import 'logic/vendor_format.dart';
import '../secure/widgets/legal_document_item.dart' show LegalDocumentItem;
import 'widgets/setting_tags.dart';
import 'widgets/reject_sheet.dart';
import 'widgets/screen_focus.dart';
import 'widgets/vendor_actions.dart';
import 'widgets/verify_code_sheet.dart';

/// The plain-text print ticket the shop can share (WhatsApp to the shop computer, a note…).
String ticketText(Json order) {
  final customer = asJson(order['customer']);
  final lines = <String?>[
    'PrintBot order ${orderRef(order['id'])} — ${serviceLabel(order['service_type'])}',
    order['customer'] is Map ? 'Customer: ${personName(customer['first_name'], customer['last_name'])}' : null,
    '',
    for (final (index, item) in asJsonList(order['items']).indexed) ...[
      () {
        final pages = asInt(item['page_count']);
        final name = asBool(item['sealed']) == true ? 'Legal document (end-to-end encrypted: open it in PrintBot)' : (asString(item['original_name']) ?? 'File');
        return '${index + 1}. $name${pages != null && pages != 0 ? ' (${pluralize(pages, 'page')})' : ''}';
      }(),
      '   ${describeItemSettings(item['settings'], asInt(item['page_count']), item['type'] == 'document').join(' · ')}',
      asString(asJson(item['settings'])['notes']) != null ? '   Note: ${asJson(item['settings'])['notes']}' : null,
    ],
    for (final entry in asJsonList(order['stationery_items'])) '+ ${entry['name']} × ${entry['quantity']}',
    '',
    order['coupon'] is Map ? 'Offer ${asJson(order['coupon'])['code']}: −${formatPrice(asJson(order['coupon'])['discount'])}' : null,
    'Total: ${formatPrice(order['total_price'])}',
  ];
  return lines.whereType<String>().join('\n');
}

/// Shop's print ticket (expoPrintbotApp app/(private)/(more)/vendor-order/[id].tsx): a cobalt hero (order ref, service,
/// when it was placed, status) → customer, total and the time left, overlapping it → every setting in plain words,
/// customer notes, the earning and the GST invoice once collected, one primary action in the bottom bar. Refreshes
/// every 10 s while in front and not final.
class VendorOrderScreen extends ConsumerStatefulWidget {
  const VendorOrderScreen({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<VendorOrderScreen> createState() => _VendorOrderScreenState();
}

class _VendorOrderScreenState extends ConsumerState<VendorOrderScreen> {
  // Made in initState: a first use in dispose would look up the ProviderScope from a deactivated element.
  late final VendorActions _actions;
  Timer? _poll;

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _actions = VendorActions(ProviderScope.containerOf(context, listen: false))..addListener(_changed);
    _poll = pollWhile(const Duration(seconds: 10), () {
      if (!isInFront(context)) return false;
      return !isFinalOrderStatus(ref.read(vendorOrderProvider(widget.orderId)).value?['status']);
    }, () => ref.invalidate(vendorOrderProvider(widget.orderId)));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _actions.removeListener(_changed);
    _actions.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final items = asJsonList(ref.read(vendorOrderProvider(widget.orderId)).value?['items']);
    for (final item in items) {
      final fileId = asString(item['file_id']);
      if (asBool(item['sealed']) == true && fileId != null) ref.invalidate(sealedFileProvider(fileId));
    }
    await ref.refresh(vendorOrderProvider(widget.orderId).future).then<void>((_) {}, onError: (_) {});
  }

  /// The order as the board's sheets want it (id, status, total, customer name).
  Json _record(Json order) {
    final customer = asJson(order['customer']);
    return {
      'id': order['id'],
      'status': order['status'],
      'total_price': order['total_price'],
      'customer_name': order['customer'] is Map ? personName(customer['first_name'], customer['last_name']) : null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final orderQuery = ref.watch(vendorOrderProvider(widget.orderId));
    final order = orderQuery.value;
    final spec = order != null ? nextAction(order['status']) : null;
    final loading = orderQuery.isLoading && !orderQuery.hasValue;
    // Offline the ticket is the saved copy and its actions wait for the connection.
    final online = isOnline(ref);

    Widget body;
    if (loading) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 5, withLeading: true);
    } else if (order == null && orderQuery.hasError && asApiError(orderQuery.error!).status == 404) {
      // The API hides a shop's orders while it isn't approved.
      body = const EmptyState(
        key: ValueKey('hidden'),
        card: true,
        tone: TileTone.warning,
        icon: LucideIcons.store,
        title: "You can't open this order.",
        message: "Orders open only while your shop is approved. If it is, this order isn't one of yours. Questions? Write to support@printbot.cloud.",
      );
    } else if (order == null) {
      body = EmptyState(
        key: const ValueKey('failed'),
        card: true,
        tone: TileTone.danger,
        title: "Couldn't load this order.",
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(vendorOrderProvider(widget.orderId)),
      );
    } else {
      body = _TicketBody(key: const ValueKey('ticket'), order: order);
    }

    final footer = order != null && spec != null
        ? BottomBar(hint: online ? null : "You're offline. ${offlineActionName(spec.action)} needs the internet.", children: [
            Row(children: [
              if (canReject(order['status'])) ...[
                SizedBox(
                  width: 110,
                  child: PbButton(
                    size: ButtonSize.lg,
                    variant: ButtonVariant.destructiveSecondary,
                    label: 'Reject',
                    fullWidth: true,
                    onPressed: online ? () => showRejectSheet(context, orderId: '${order['id']}', amount: order['total_price']) : null,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: PbButton(
                  size: ButtonSize.lg,
                  label: spec.label,
                  icon: spec.icon,
                  fullWidth: true,
                  loading: _actions.pendingFor('${order['id']}'),
                  onPressed: !online
                      ? null
                      : () => spec.action == VendorAction.verify
                          ? showVerifyCodeSheet(context, readyOrders: [_record(order)], orderId: '${order['id']}')
                          : _actions.run(spec.action, '${order['id']}'),
                ),
              ),
            ]),
          ])
        : null;

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: orderRef(widget.orderId),
      brandHeader: _TicketHero(order: order, orderId: widget.orderId),
      onRefresh: _refresh,
      footer: AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 220)),
        transitionBuilder: (child, animation) => SizeReveal(sizeFactor: CurvedAnimation(parent: animation, curve: Motion.ease), child: child),
        child: footer == null ? const SizedBox(key: ValueKey('none'), width: double.infinity) : KeyedSubtree(key: ValueKey('bar-${spec?.action}'), child: footer),
      ),
      children: [SmoothSwitcher(child: body)],
    );
  }
}

/// The print ticket's page header (voltrack): the order number, its status as a tag, the service and when it was
/// placed under it.
class _TicketHero extends StatelessWidget implements PageHeaderSource {
  const _TicketHero({required this.order, required this.orderId});
  final Json? order;
  final String orderId;

  @override
  PageHeaderParts pageHeader({bool? back, VoidCallback? onBack}) {
    final order = this.order;
    final placed = order != null ? formatDateTimeOf(order['created_at']) : null;
    return PageHeaderParts(
      header: PageHeader(
        title: orderRef(order?['id'] ?? orderId),
        tags: [if (order != null) Pill(label: orderStatusLabel(order['status'], Audience.vendor), tone: orderStatusTone(order['status']), ring: true)],
        subtitle: order != null ? [serviceLabel(order['service_type']), if (placed != null) 'placed $placed'].join(' · ') : 'Print ticket',
        back: back,
        onBack: onBack,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PageHeaderBlock(parts: pageHeader());
}

class _TicketBody extends ConsumerStatefulWidget {
  const _TicketBody({super.key, required this.order});
  final Json order;

  @override
  ConsumerState<_TicketBody> createState() => _TicketBodyState();
}

class _TicketBodyState extends ConsumerState<_TicketBody> {
  DateTime _now = DateTime.now();
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _call(String? phone) async {
    final cleaned = (phone ?? '').replaceAll(RegExp(r'[^\d+]'), '');
    var ok = false;
    if (cleaned.isNotEmpty) {
      try {
        ok = await launchUrl(Uri(scheme: 'tel', path: cleaned));
      } catch (_) {
        ok = false;
      }
    }
    if (!ok && mounted) notify(context, "Can't place a call", "The customer's number is unavailable.");
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final order = widget.order;
    final status = normalizeStatus(order['status']);
    final deadline = orderDeadline(order);
    final left = deadline?.difference(_now);
    final tone = left != null ? deadlineTone(left) : DeadlineTone.neutral;
    final items = asJsonList(order['items']);
    final stationery = asJsonList(order['stationery_items']);
    final notes = items.where((item) => asString(asJson(item['settings'])['notes']) != null).toList();
    // The API gives a shop the files from a new order (to check them before accepting) until it's ready (view sessions).
    final filesOpen = shopCanOpenFiles(status);
    final customer = asJson(order['customer']);
    final hasCustomer = order['customer'] is Map;
    final customerName = hasCustomer ? personName(customer['first_name'], customer['last_name'], 'Customer') : 'Customer';
    final customerFirst = firstName(customer['first_name']).isNotEmpty ? firstName(customer['first_name']) : (firstName(customerName).isNotEmpty ? firstName(customerName) : 'Customer');
    final counting = left != null && const ['PAID', 'ACCEPTED', 'PRINTING'].contains(status);
    final deadlineText = left != null && left <= Duration.zero ? 'Past the 24 h deadline' : '${formatDuration(left ?? Duration.zero)} left to finish';
    final pickupCloses = status == 'READY' ? formatDateTimeOf(order['pickup_closes_at']) : null;
    final uncollectedAt = formatDateTimeOf(order['uncollected_at']);
    final coupon = order['coupon'] is Map ? asJson(order['coupon']) : null;
    // PrintBot's offers cost the shop nothing; its own offers come off its price.
    final offer = coupon == null
        ? null
        : coupon['funded_by'] == 'platform'
            ? 'PrintBot offer ${coupon['code']}: PrintBot pays ${formatPrice(coupon['discount'])} of the price'
            : 'Your offer ${coupon['code']}: −${formatPrice(coupon['discount'])}';
    final (deadlineBg, deadlineFg, stripTone) = switch (tone) {
      DeadlineTone.danger => (p.dangerSubtle, p.dangerText, TextTone.dangerText),
      DeadlineTone.warning => (p.warningSubtle, p.warningText, TextTone.warningText),
      DeadlineTone.neutral => (p.surfaceSunken, p.textSecondary, TextTone.textSecondary),
    };
    final earnings = order['earnings'] is Map ? asJson(order['earnings']) : null;

    final sections = <Widget?>[
      PbCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          Row(children: [
            Expanded(
              child: Row(children: [
                Avatar(name: customerName, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const PbText('Customer', variant: TextVariant.caption, tone: TextTone.textTertiary),
                    PbText(customerFirst, variant: TextVariant.bodyStrong, maxLines: 1),
                  ]),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Semantics(
              container: true,
              label: 'Total ${formatPrice(order['total_price'])}',
              excludeSemantics: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                const PbText('Total', variant: TextVariant.caption, tone: TextTone.textTertiary, align: TextAlign.right),
                PbText(formatPrice(order['total_price']), variant: TextVariant.headline, tabular: true, align: TextAlign.right),
              ]),
            ),
          ]),
          if (counting) _InfoStrip(icon: LucideIcons.clock, bg: deadlineBg, fg: deadlineFg, tone: stripTone, text: deadlineText),
          if (pickupCloses != null) _InfoStrip(icon: LucideIcons.hourglass, bg: p.surfaceSunken, fg: p.textSecondary, tone: TextTone.textSecondary, text: 'Customer can collect until $pickupCloses'),
          if (offer != null) _InfoStrip(icon: LucideIcons.ticket_percent, bg: p.successSubtle, fg: p.successText, tone: TextTone.successText, text: offer),
        ], 12)),
      ),
      if (status == 'READY' && asString(order['pickup_otp']) != null) _PickupCodeCard(order: order),
      offlineNotice(ref, [vendorOrderSlot(asString(order['id']) ?? '')]),
      if (status == 'PAID' && asBool(order['closed_when_placed']) == true)
        const PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: 'Placed while you were closed',
          text: 'Check the files, then accept or reject it in your first hour after opening. The customer gets a full refund if you reject.',
        ),
      if (status == 'UNCOLLECTED')
        PbBanner(
          inset: true,
          tone: BannerTone.info,
          icon: LucideIcons.package_check,
          title: 'Not collected',
          text:
              "The pickup window closed${uncollectedAt != null ? ' on $uncollectedAt' : ''}, so the order is closed. You're still paid for it${asString(earnings?['settlement_id']) != null ? " (it's in a payout)" : ' in your next payout'}.",
        ),
      if (notes.isNotEmpty)
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: 'Notes from the customer',
          text: notes.map((item) => '${asString(item['original_name']) ?? 'File'}: ${asJson(item['settings'])['notes']}').join('\n'),
        ),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Semantics(header: true, child: PbText('Print (${items.length + stationery.length})', variant: TextVariant.calloutStrong)),
        ),
        for (final item in items)
          asBool(item['sealed']) == true
              ? PbCard(flat: true, child: LegalDocumentItem(item: item, audience: 'shop', framed: true))
              : _ItemCard(item: item, orderId: '${order['id']}', canOpen: filesOpen),
        if (isActiveStatus(status) && items.any((item) => asBool(item['sealed']) != true && item['file_available'] != false))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PbText(status == 'PAID' ? checkBeforeAcceptNote : printOnComputerNote, variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ),
        if (stationery.isNotEmpty)
          ListSection(children: [
            for (final entry in stationery)
              ListRow(icon: LucideIcons.pencil, iconTone: TileTone.stationery, title: '${entry['name']} × ${entry['quantity']}', value: formatPrice(entry['line_total'])),
          ]),
      ], 12)),
      if (earnings != null) _EarningSection(order: order, earnings: earnings),
      if (asJsonList(order['invoices']).isNotEmpty) InvoiceSection(invoices: asJsonList(order['invoices']), footer: "Issued in your shop's name to the customer."),
      ListSection(children: [
        if (asString(customer['phone']) != null)
          ListRow(icon: LucideIcons.phone, iconTone: TileTone.brand, title: 'Call customer', tint: true, chevron: false, onPressed: () => _call(asString(customer['phone']))),
        ListRow(
          icon: LucideIcons.share_2,
          iconTone: TileTone.brand,
          title: 'Share print ticket',
          tint: true,
          chevron: false,
          onPressed: () => SharePlus.instance.share(ShareParams(text: ticketText(order), title: 'Order ${orderRef(order['id'])}', subject: 'Order ${orderRef(order['id'])}')).ignore(),
        ),
      ]),
    ];
    final shown = sections.whereType<Widget>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (index, child) in spaced(shown, 24).indexed) index.isEven ? StaggeredIn(index: index ~/ 2, child: child) : child,
    ]);
  }
}

/// A ready order's pickup code, to find its package and to check what the customer says, and the label to stick on it.
class _PickupCodeCard extends ConsumerStatefulWidget {
  const _PickupCodeCard({required this.order});
  final Json order;

  @override
  ConsumerState<_PickupCodeCard> createState() => _PickupCodeCardState();
}

class _PickupCodeCardState extends ConsumerState<_PickupCodeCard> {
  bool _printing = false;

  Future<void> _print() async {
    setState(() => _printing = true);
    await printLabels(ProviderScope.containerOf(context, listen: false), ['${widget.order['id']}']);
    if (mounted) setState(() => _printing = false);
  }

  @override
  Widget build(BuildContext context) {
    final code = asString(widget.order['pickup_otp'])!;
    final printed = formatDateTimeOf(widget.order['label_printed_at']);
    final labels = ref.watch(labelSettingsProvider).value;
    final online = isOnline(ref);
    return PbCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PbText('Pickup code', variant: TextVariant.caption, tone: TextTone.textTertiary),
          const SizedBox(height: 2),
          Semantics(
            label: 'Pickup code ${code.split('').join(' ')}',
            excludeSemantics: true,
            child: Text(
              spacedCode(code),
              style: TextStyle(fontFamily: 'monospace', fontSize: 32, height: 38 / 32, fontWeight: FontWeight.w700, color: context.pb.text),
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
            ),
          ),
          const SizedBox(height: 6),
          const PbText("Let the customer say their code first, then hand over the package with the same one. Don't read it out.", variant: TextVariant.footnote, tone: TextTone.textSecondary),
        ]),
        if (labels != null && labels.enabled) ...[
          Row(children: [
            Expanded(
              child: PbButton(
                label: printed != null ? 'Print again' : 'Print label',
                icon: LucideIcons.printer,
                variant: printed != null ? ButtonVariant.secondary : ButtonVariant.tinted,
                fullWidth: true,
                loading: _printing,
                onPressed: online ? _print : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PbButton(
                label: 'Share label',
                icon: LucideIcons.share_2,
                variant: ButtonVariant.secondary,
                fullWidth: true,
                onPressed: online ? () => shareLabel(ProviderScope.containerOf(context, listen: false), '${widget.order['id']}') : null,
              ),
            ),
          ]),
          if (printed != null) PbText('Label printed $printed', variant: TextVariant.footnote, tone: TextTone.textTertiary),
        ] else if (labels != null)
          PbButton(label: 'Have a label printer? Print it on a sticker', variant: ButtonVariant.plain, icon: LucideIcons.tag, onPressed: () => context.push('/pickup-labels')),
      ], 12)),
    );
  }
}

/// A tinted strip inside the facts card: the time left, the pickup window or the offer.
class _InfoStrip extends StatelessWidget {
  const _InfoStrip({required this.icon, required this.bg, required this.fg, required this.tone, required this.text});
  final IconData icon;
  final Color bg, fg;
  final TextTone tone;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: text,
        excludeSemantics: true,
        child: AnimatedContainer(
          duration: Motion.of(context, const Duration(milliseconds: 300)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(context.radii.control)),
          child: Row(children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.press),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                child: PbText(text, key: ValueKey(text), variant: TextVariant.subheadStrong, tone: tone, tabular: true),
              ),
            ),
          ]),
        ),
      );
}

/// "Your earning": what this order pays the shop. Fees were fixed when the order was placed.
class _EarningSection extends StatelessWidget {
  const _EarningSection({required this.order, required this.earnings});
  final Json order, earnings;

  @override
  Widget build(BuildContext context) {
    final note = earningNote(order);
    if (note.nothing) {
      return ListSection(header: 'Your earning', children: [ListRow(title: 'Nothing to pay out', subtitle: note.text, value: formatPrice(0))]);
    }
    return FeeBreakdownSection(
      header: 'Your earning',
      lines: earningsLines(
        EarningsFigures.fromOrder(earnings, order['total_price']),
        BreakdownRates(feePercent: asDouble(earnings['fee_percent']), cycle: asInt(earnings['payout_cycle'])),
        totalLabel: order['coupon'] is Map ? 'Customer paid' : 'Order total',
        offer: orderOffer(order),
      ),
      footer: note.text,
      notice: note.hold,
    );
  }
}

/// One file to print: type tile, name and pages, every setting as a tag so it reads at the counter, then Open (view
/// only, through a view session: PDFs, photos, and Word files as the PDF the server makes of them), from a new order
/// (so the shop can check it before accepting) until the order is ready.
class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item, required this.orderId, required this.canOpen});
  final Json item;
  final String orderId;
  final bool canOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final isDocument = item['type'] == 'document';
    final pages = asInt(item['page_count']);
    final settings = describeItemSettings(item['settings'], pages, isDocument);
    final name = asString(item['original_name']) ?? (isDocument ? 'Document' : 'Photo');
    final fileId = asString(item['file_id']);
    return PbCard(
      flat: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Row(children: [
          IconTile(isDocument ? LucideIcons.file_text : LucideIcons.image, tone: isDocument ? TileTone.documents : TileTone.photos, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(name, variant: TextVariant.bodyStrong, maxLines: 2),
              if (pages != null && pages != 0) PbText(pluralize(pages, 'page'), variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
            ]),
          ),
        ]),
        if (settings.isNotEmpty) SettingTags(settings: settings),
        if (item['file_available'] == false)
          Row(children: [
            Icon(LucideIcons.triangle_exclamation_point, size: 16, color: p.warningText),
            const SizedBox(width: 6),
            const Expanded(child: PbText('File deleted after 24 hours.', variant: TextVariant.footnote, tone: TextTone.warningText)),
          ])
        else if (canOpen && fileId != null)
          PbButton(
            label: 'Open',
            icon: LucideIcons.eye,
            variant: ButtonVariant.tinted,
            fullWidth: true,
            semanticLabel: 'Open $name',
            onPressed: () => context.push('/order-file/${Uri.encodeComponent(fileId)}?orderId=${Uri.encodeQueryComponent(orderId)}'),
          ),
      ], 12)),
    );
  }
}
