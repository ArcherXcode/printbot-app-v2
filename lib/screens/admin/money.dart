import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'data/badges.dart';
import '../../features/fees/fees.dart';
import 'data/paged_query.dart';
import 'widgets/admin_rows.dart';
import 'widgets/mark_paid_sheet.dart';
import '../../features/orders/notifications_bell.dart';
import 'widgets/reason_sheet.dart';

const _paymentFilters = [('all', 'All'), ('paid', 'Paid'), ('failed', 'Failed'), ('created', 'Awaiting')];
const _refundFilters = [('all', 'All'), ('failed', 'Failed'), ('pending', 'Pending'), ('processed', 'Refunded'), ('rejected', 'Declined')];
const _payoutFilters = [('all', 'All'), ('manual_required', 'Manual'), ('pending', 'Scheduled'), ('processing', 'Processing'), ('failed', 'Failed'), ('completed', 'Paid')];
const _tabs = ['payments', 'refunds', 'payouts'];

/// Money (expoPrintbotApp app/(private)/(tabs)/(money)/money.tsx, §6 mobile), laid out like Overview: a brand header
/// (what needs handling, with chips that open it) → Payments / Refunds / Payouts on a card overlapping it, a search
/// pill for payments and status chips. Refunds: Retry · Decline (reason). Payouts: Mark as paid (bank reference).
class AdminMoneyScreen extends ConsumerStatefulWidget {
  const AdminMoneyScreen({super.key});

  @override
  ConsumerState<AdminMoneyScreen> createState() => _AdminMoneyScreenState();
}

class _AdminMoneyScreenState extends ConsumerState<AdminMoneyScreen> with AdminLinkTarget {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _lists = {for (final tab in _tabs) tab: PagedQuery(pageSize: AdminApi.pageSize)};
  final _stale = <String>{};
  String _tab = 'payments';
  String _paymentFilter = 'all', _refundFilter = 'all', _payoutFilter = 'all';
  String _q = '';
  Timer? _debounce;

  PagedQuery get _active => _lists[_tab]!;

  @override
  String get linkPath => '/money';

  /// Overview links: `tab=refunds&status=failed`, `tab=payouts&status=manual_required`.
  @override
  void applyLink(Map<String, String> params) {
    final tab = params['tab'];
    final status = params['status'];
    if (_tabs.contains(tab)) _tab = tab!;
    if (tab == 'refunds' && status != null && status.isNotEmpty) _refundFilter = status;
    if (tab == 'payouts' && status != null && status.isNotEmpty) _payoutFilter = status;
    _reload();
  }

  @override
  void initState() {
    super.initState();
    listenForLinks();
    _reload();
    attachLoadMore(_scroll, () => _active.loadMore());
    for (final list in _lists.values) {
      list.addListener(() => loadMoreIfShort(_scroll, () => _active.loadMore()));
    }
    ref.listenManual(adminRevisionProvider, (_, _) {
      _stale.addAll(_tabs.where((tab) => tab != _tab));
      _active.refresh();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    for (final list in _lists.values) {
      list.dispose();
    }
    super.dispose();
  }

  /// Loads the shown tab's list for its filters (the other tabs keep theirs until they're shown again).
  void _reload() {
    final api = ref.read(adminApiProvider);
    final list = _active;
    switch (_tab) {
      case 'payments':
        final q = _q;
        final status = _paymentFilter == 'all' ? null : _paymentFilter;
        list.setQuery((q, status), (page, limit) => api.payments(page, limit, q: q.isEmpty ? null : q, status: status));
      case 'refunds':
        final status = _refundFilter == 'all' ? null : _refundFilter;
        list.setQuery(status ?? '', (page, limit) => api.refunds(page, limit, status: status));
      default:
        final filter = _payoutFilter;
        list.setQuery(filter, (page, limit) => filter == 'manual_required'
            ? api.payouts(page, limit, payoutStatus: 'manual_required')
            : api.payouts(page, limit, status: filter == 'all' ? null : filter));
    }
    if (_stale.remove(_tab)) list.refresh();
  }

  void _setTab(String tab) => setState(() {
        _tab = tab;
        _reload();
      });

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _q = text.trim());
      _reload();
    });
  }

  void _refundActions(Json refund) {
    final status = '${refund['status']}'.toLowerCase();
    final open = status == 'failed' || status == 'pending';
    final customer = asString(refund['customer_name']);
    final lastError = asString(refund['last_error']);
    final reason = asString(refund['reason']);
    final orderId = asString(refund['order_id']);
    showActionSheet(
      context,
      title: 'Refund ${formatMoneyFixed(refund['amount'])}${customer != null ? ' to $customer' : ''}',
      message: lastError != null ? 'Last error: $lastError' : (reason != null ? plainReason(reason) : null),
      options: [
        if (open) ...[
          SheetOption('Retry refund', () async {
            try {
              await adminMutation(ref, (api) => api.retryRefund('${refund['id']}'));
              Toasts.success('Refund sent to Razorpay again');
            } catch (error) {
              Toasts.error("Couldn't retry the refund", description: asApiError(error).message);
            }
          }),
          SheetOption('Decline refund…', destructive: true, () {
            showReasonSheet(
              context,
              title: 'Decline refund',
              consequence:
                  "The customer won't get ${formatMoneyFixed(refund['amount'])} back through PrintBot. Only decline when the money was returned another way or the refund is not owed. The customer gets your reason by notification and email.",
              confirmLabel: 'Decline refund',
              destructive: true,
              onConfirm: (reason) => adminMutation(ref, (api) => api.declineRefund('${refund['id']}', reason)),
            );
          }),
        ],
        if (orderId != null) SheetOption('View order', () => AdminNav.openOrder(context, orderId)),
      ],
    );
  }

  void _payoutActions(Json payout) {
    final done = payout['status'] == 'completed' || payout['payout_status'] == 'manual_paid';
    final blocked = done ? null : payoutBlocked(payout);
    // Itemised payouts show how they add up; older ones only have the net amount.
    final breakdown = payoutSummaryText(payout, formatMoneyFixed);
    final cycle = toFiniteNumber(payout['payout_cycle']);
    final orders = toFiniteNumber(payout['order_count']);
    final lastError = asString(payout['last_error']);
    final message = [
      if (cycle != null && cycle != 0) '${cycleLabel(cycle)} payouts${orders != null && orders != 0 ? ' · ${pluralize(orders, 'order')}' : ''}',
      ?breakdown,
      ?blocked,
      if (lastError != null) 'Last error: $lastError',
    ].join('\n\n');
    showActionSheet(
      context,
      title: '${asString(payout['business_legal_name']) ?? 'Payout'} · ${formatMoneyFixed(payout['amount'])}',
      message: message.isEmpty ? null : message,
      options: [
        if (!done && blocked == null) SheetOption('Mark as paid…', () => showMarkPaidSheet(context, ref, payout)),
        SheetOption('View shop', () => AdminNav.openShop(context, '${payout['vendor_id']}')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(adminDashboardProvider).value;
    final attention = dashboard?['attention'] is Map ? asJson(dashboard!['attention']) : null;
    int count(String key) => toFiniteNumber(attention?[key])?.round() ?? 0;
    final todo = [
      ('failed', 'Failed refunds', count('failed_refunds'), LucideIcons.triangle_exclamation_point, () => setState(() {
            _tab = 'refunds';
            _refundFilter = 'failed';
            _reload();
          })),
      ('pending', 'Refunds waiting', count('pending_refunds'), LucideIcons.rotate_ccw, () => setState(() {
            _tab = 'refunds';
            _refundFilter = 'pending';
            _reload();
          })),
      ('manual', 'Pay manually', count('payouts_manual'), LucideIcons.landmark, () => setState(() {
            _tab = 'payouts';
            _payoutFilter = 'manual_required';
            _reload();
          })),
    ].where((entry) => entry.$3 > 0).toList();
    final todoCount = todo.fold<int>(0, (sum, entry) => sum + entry.$3);

    final header = BrandHeader(
      leading: const Wordmark(onBrand: true),
      actions: const [NotificationsBell()],
      pageTitle: 'Money',
      headlineTone: todoCount > 0 ? StatusTone.warning : StatusTone.neutral,
      title: todoCount > 0 ? '${pluralize(todoCount, 'item')} to handle' : (attention != null ? 'Nothing to handle' : 'Payments and payouts'),
      subtitle: todoCount > 0 ? 'Refunds and payouts waiting on you.' : (attention != null ? 'Refunds and payouts are on track.' : null),
      children: [
        if (todo.isNotEmpty)
          BrandChipRow(children: [
            for (final entry in todo) BrandChip(key: ValueKey(entry.$1), icon: entry.$4, value: entry.$3, label: entry.$2, semanticHint: 'Shows these', onPressed: entry.$5),
          ]),
      ],
    );

    final (filterLabel, options, value, onFilter) = switch (_tab) {
      'payments' => ('Payment status', _paymentFilters, _paymentFilter, (String next) => _paymentFilter = next),
      'refunds' => ('Refund status', _refundFilters, _refundFilter, (String next) => _refundFilter = next),
      _ => ('Payout status', _payoutFilters, _payoutFilter, (String next) => _payoutFilter = next),
    };

    return ListenableBuilder(
      listenable: _active,
      builder: (context, _) {
        final list = _active;
        final rows = list.items;
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.none,
          title: 'Money',
          brandHeader: header,
          controller: _scroll,
          gap: 12,
          onRefresh: list.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Money',
              segments: const [Segment('payments', 'Payments'), Segment('refunds', 'Refunds'), Segment('payouts', 'Payouts')],
              value: _tab,
              onChanged: _setTab,
            ),
            if (_tab == 'payments') Padding(padding: context.gutter, child: SearchField(controller: _search, placeholder: 'Razorpay ID or order ref', onChanged: _onSearch)),
            Padding(
              padding: context.gutter,
              child: Semantics(
                label: filterLabel,
                container: true,
                child: ChipGroup(children: [
                  for (final option in options)
                    PbChip(
                      label: option.$2,
                      selected: value == option.$1,
                      onPressed: () => setState(() {
                        onFilter(option.$1);
                        _reload();
                      }),
                    ),
                ]),
              ),
            ),
            SmoothSwitcher(child: KeyedSubtree(key: ValueKey(_tab), child: _body(list, rows))),
            ListFooter(loading: list.isFetchingNextPage),
          ],
        );
      },
    );
  }

  Widget _body(PagedQuery list, List<Json> rows) {
    if (list.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 7, withLeading: true);
    if (rows.isEmpty) {
      if (list.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load this list.",
          message: asApiError(list.error!).message,
          actionLabel: 'Try again',
          onAction: list.refresh,
        );
      }
      final clear = (_tab == 'refunds' && _refundFilter == 'failed') || (_tab == 'payouts' && _payoutFilter == 'manual_required');
      return EmptyState(
        key: ValueKey('empty-$_tab-$_refundFilter-$_payoutFilter-$_q'),
        icon: clear
            ? LucideIcons.circle_check
            : switch (_tab) {
                'refunds' => LucideIcons.rotate_ccw,
                'payouts' => LucideIcons.landmark,
                _ => _q.isNotEmpty ? LucideIcons.search_x : LucideIcons.credit_card,
              },
        tone: clear ? TileTone.success : TileTone.brand,
        title: switch (_tab) {
          'refunds' => _refundFilter == 'failed' ? 'No refunds need attention.' : 'No refunds here.',
          'payouts' => _payoutFilter == 'manual_required' ? 'No payouts to pay manually.' : 'No payouts here.',
          _ => _q.isNotEmpty ? 'No payments match “$_q”.' : 'No payments here.',
        },
      );
    }
    return ListSection(key: const ValueKey('list'), children: [
      for (var index = 0; index < rows.length; index++)
        StaggeredIn(
          key: ValueKey('$_tab-${rows[index]['id']}'),
          index: index,
          child: switch (_tab) {
            'payments' => _PaymentRow(payment: rows[index], separator: index < rows.length - 1),
            'refunds' => _RefundRow(refund: rows[index], separator: index < rows.length - 1, onPressed: () => _refundActions(rows[index])),
            _ => _PayoutRow(payout: rows[index], separator: index < rows.length - 1, onPressed: () => _payoutActions(rows[index])),
          },
        ),
    ]);
  }
}

/// Money row (dense, inside the grouped card): icon tile tinted by status, who, amount (bold, tabular), mono ref ·
/// details, the error in danger text, then the status pill, a mono id and the time.
class MoneyRow extends StatelessWidget {
  const MoneyRow({
    super.key,
    required this.icon,
    required this.title,
    required this.amount,
    required this.badge,
    required this.time,
    required this.semanticLabel,
    this.reference,
    this.details,
    this.error,
    this.meta,
    this.onPressed,
    this.navigates = false,
    this.separator = false,
    this.semanticHint,
  });

  final IconData icon;
  final String title, amount, time, semanticLabel;
  final BadgeSpec badge;
  final String? reference, details, error, meta, semanticHint;
  final VoidCallback? onPressed;

  /// Opens another screen (chevron) rather than an action sheet.
  final bool navigates;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final hasDetails = details != null && details!.isNotEmpty;
    return DenseRow(
      separator: separator,
      semanticLabel: semanticLabel,
      semanticHint: semanticHint,
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          IconTile(icon, tone: tileToneOf(badge.tone), size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: PbText(title, variant: TextVariant.bodyStrong, maxLines: 1)),
                const SizedBox(width: 10),
                PbText(amount, variant: TextVariant.bodyStrong, tabular: true),
              ]),
              if (reference != null || hasDetails) ...[
                const SizedBox(height: 3),
                Text.rich(
                  TextSpan(children: [
                    if (reference != null) TextSpan(text: reference, style: PbText.styleOf(context, TextVariant.mono, color: p.textSecondary)),
                    if (hasDetails) TextSpan(text: '${reference != null ? ' · ' : ''}$details'),
                  ]),
                  style: PbText.styleOf(context, TextVariant.footnote, color: p.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
                ),
              ],
              if (error != null) ...[const SizedBox(height: 3), PbText(error!, variant: TextVariant.footnote, tone: TextTone.dangerText, maxLines: 3)],
              const SizedBox(height: 7),
              Row(children: [
                Expanded(
                  // The pill keeps its width (RN's Badge doesn't shrink); the id takes the rest and is cut in the middle
                  // only when it doesn't fit.
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(children: [
                      ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth - (meta != null ? 8 : 0)), child: Pill(label: badge.label, tone: badge.tone)),
                      if (meta != null) ...[const SizedBox(width: 8), Flexible(child: MiddleText(meta!, variant: TextVariant.mono, tone: TextTone.textTertiary))],
                    ]),
                  ),
                ),
                const SizedBox(width: 10),
                PbText(time, variant: TextVariant.footnote, tone: TextTone.textTertiary, tabular: true),
              ]),
            ]),
          ),
          if (onPressed != null && navigates) ...[const SizedBox(width: 12), const RowChevron()],
        ]),
      ),
    );
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment, required this.separator});
  final Json payment;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final badge = paymentBadge(payment['status']);
    final orderId = asString(payment['order_id']);
    final customer = asString(payment['customer_name']);
    return MoneyRow(
      icon: LucideIcons.credit_card,
      title: customer ?? 'Customer',
      amount: formatMoneyFixed(payment['amount']),
      reference: orderId != null ? orderRef(orderId) : null,
      details: asString(payment['vendor_name']),
      error: asString(payment['failure_reason']),
      meta: asString(payment['razorpay_payment_id']) ?? asString(payment['razorpay_id']),
      badge: badge,
      time: formatAdminShort(payment['paid_at'] ?? payment['created_at']),
      onPressed: orderId != null ? () => AdminNav.openOrder(context, orderId) : null,
      navigates: true,
      separator: separator,
      semanticLabel: 'Payment ${formatMoneyFixed(payment['amount'])} from ${customer ?? 'customer'}, ${badge.label}',
      semanticHint: orderId != null ? 'Opens the order' : null,
    );
  }
}

class _RefundRow extends StatelessWidget {
  const _RefundRow({required this.refund, required this.separator, required this.onPressed});
  final Json refund;
  final bool separator;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final badge = refundBadge(refund['status']);
    final attempts = toFiniteNumber(refund['attempts'])?.round() ?? 0;
    final orderId = asString(refund['order_id']);
    final customer = asString(refund['customer_name']);
    final reason = asString(refund['reason']);
    final lastError = asString(refund['last_error']);
    return MoneyRow(
      icon: LucideIcons.rotate_ccw,
      title: customer ?? 'Customer',
      amount: formatMoneyFixed(refund['amount']),
      reference: orderId != null ? orderRef(orderId) : null,
      details: [?asString(refund['vendor_name']), if (reason != null) plainReason(reason)].join(' · '),
      error: lastError != null ? '${attempts > 0 ? '$attempts ${attempts == 1 ? 'attempt' : 'attempts'} · ' : ''}$lastError' : null,
      badge: badge,
      time: formatAdminShort(refund['processed_at'] ?? refund['created_at']),
      onPressed: onPressed,
      separator: separator,
      semanticLabel: 'Refund ${formatMoneyFixed(refund['amount'])} to ${customer ?? 'customer'}, ${badge.label}',
      semanticHint: 'Shows refund actions',
    );
  }
}

class _PayoutRow extends StatelessWidget {
  const _PayoutRow({required this.payout, required this.separator, required this.onPressed});
  final Json payout;
  final bool separator;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final badge = payoutBadge(payout['status'], payout['payout_status']);
    final gross = toFiniteNumber(payout['gross_amount']);
    final fees = (toFiniteNumber(payout['gateway_fee']) ?? 0) + (toFiniteNumber(payout['commission']) ?? 0) + (toFiniteNumber(payout['commission_gst']) ?? 0);
    final adjustments = toFiniteNumber(payout['adjustments']) ?? 0;
    final offers = toFiniteNumber(payout['offer_discount']) ?? 0;
    final held = payoutHeld(payout);
    final start = parseDate(payout['period_start']);
    final end = parseDate(payout['period_end']);
    final bank = asString(payout['bank_last4']);
    final name = asString(payout['business_legal_name']);
    return MoneyRow(
      icon: LucideIcons.landmark,
      title: name ?? 'Shop',
      amount: formatMoneyFixed(payout['amount']),
      details: [
        if (start != null && end != null) '${dayMonth(start)} – ${dayMonth(end)}',
        if (gross != null)
          '${pluralize(toFiniteNumber(payout['order_count']) ?? 0, 'order')} · ${formatMoneyFixed(gross)} sales${offers > 0 ? ' + ${formatMoneyFixed(offers)} PrintBot offers' : ''} − ${formatMoneyFixed(fees)} fees${adjustments < 0 ? ' − ${formatMoneyFixed(-adjustments)} refunds' : ''}',
        if (bank != null) 'Account ••$bank',
        if (held) 'On hold',
      ].join(' · '),
      error: asString(payout['last_error']),
      badge: badge,
      time: formatAdminShort(payout['updated_at'] ?? payout['created_at']),
      onPressed: onPressed,
      separator: separator,
      semanticLabel: 'Payout ${formatMoneyFixed(payout['amount'])} to ${name ?? 'shop'}, ${badge.label}${held ? ', on hold' : ''}',
      semanticHint: 'Shows payout actions',
    );
  }
}
