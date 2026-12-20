import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/orders/common.dart';
import '../../ui/ui.dart';
import 'orders/order_format.dart';
import '../../features/orders/orders_data.dart' show ordersRevisionProvider;

const _pageSize = 50;

/// `GET /users/payments?status=…&page=…&limit=50` (status: paid, refunded = payments with a refund, failed).
final userPaymentsProvider = FutureProvider.autoDispose.family<PageOf<Json>, ({String? status, int page})>(
  (ref, query) async {
    // Checkout placing an order or refunding a payment loads the list again.
    ref.watch(ordersRevisionProvider.select((revision) => revision.payments));
    return PageOf.fromJson(
      await ref.watch(apiClientProvider).get('/users/payments', query: {'status': query.status, 'page': query.page, 'limit': _pageSize}),
      (json) => json,
    );
  },
  retry: queryRetry,
);

const _filters = [('all', 'All', null), ('paid', 'Paid', 'paid'), ('refunded', 'Refunded', 'refunded'), ('failed', 'Failed', 'failed')];

const _emptyTitles = {'all': 'No payments yet.', 'paid': 'No paid payments.', 'refunded': 'No refunds yet.', 'failed': 'No failed payments.'};

String? _str(Object? value) => value is String && value.isNotEmpty ? value : (value is num ? '$value' : null);

/// Icon tile for a payment: a refund shows its own state, otherwise the payment's.
({IconData icon, TileTone tone}) paymentTile(Object? status, String? refundStatus) {
  if (refundStatus != null) return (icon: LucideIcons.rotate_ccw, tone: tileToneOf(refundBadge(refundStatus).tone));
  final key = '${status ?? ''}'.toLowerCase();
  if (key == 'failed') return (icon: LucideIcons.circle_x, tone: TileTone.danger);
  if (key == 'refunded') return (icon: LucideIcons.rotate_ccw, tone: TileTone.neutral);
  if (key == 'created' || key == 'pending') return (icon: LucideIcons.clock, tone: TileTone.neutral);
  return (icon: LucideIcons.credit_card, tone: TileTone.brand);
}

/// A new payment between two pages pushes one row onto the next: show it once.
List<Json> uniquePayments(Iterable<Json> rows) {
  final byKey = <String, Json>{};
  var index = 0;
  for (final row in rows) {
    byKey.putIfAbsent(_str(row['id']) ?? _str(row['payment_id']) ?? '${index++}', () => row);
  }
  return byKey.values.toList();
}

/// Payments and refunds (expoPrintbotApp app/(private)/(more)/payments.tsx, Account → Help and legal): a cobalt hero,
/// the status filter overlapping it, the payments. Tapping one opens its order.
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  String _filter = 'all';
  int _pages = 1;

  String? get _status => _filters.firstWhere((f) => f.$1 == _filter).$3;

  Future<void> _refresh() async {
    for (var page = 2; page <= _pages; page++) {
      ref.invalidate(userPaymentsProvider((status: _status, page: page)));
    }
    await ref.refresh(userPaymentsProvider((status: _status, page: 1)).future).then((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final queries = [for (var page = 1; page <= _pages; page++) ref.watch(userPaymentsProvider((status: _status, page: page)))];
    final pages = <PageOf<Json>>[];
    for (final query in queries) {
      if (query.value == null) break;
      pages.add(query.value!);
    }
    final items = uniquePayments(pages.expand((page) => page.items));
    final first = queries.first;
    final fetchingNext = queries.length > 1 && queries.last.value == null && queries.last.isLoading;
    final hasNext = !fetchingNext && hasMorePages(pages, _pageSize, knownTotal: false);

    final Widget content;
    if (first.isLoading && !first.hasValue) {
      content = const SkeletonRows(key: ValueKey('loading'), count: 5, withLeading: true);
    } else if (first.hasError && !first.hasValue) {
      content = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Couldn't load payments.",
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(userPaymentsProvider((status: _status, page: 1))),
      );
    } else if (items.isEmpty) {
      content = EmptyState(
        key: ValueKey('empty-$_filter'),
        icon: _filter == 'refunded' ? LucideIcons.rotate_ccw : LucideIcons.receipt_indian_rupee,
        title: _emptyTitles[_filter]!,
        message: _filter == 'all' ? 'Payments for your orders show up here.' : null,
      );
    } else {
      content = ListSection(key: ValueKey('list-$_filter'), footer: refundTiming, children: [
        for (var i = 0; i < items.length; i++)
          StaggeredIn(
            key: ValueKey(_str(items[i]['id']) ?? _str(items[i]['payment_id']) ?? '$i'),
            index: i,
            child: _PaymentRow(
              item: items[i],
              separator: i < items.length - 1,
              onPressed: _str(items[i]['order_id']) == null ? null : () => context.go('/orders/${_str(items[i]['order_id'])}'),
            ),
          ),
      ]);
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Payments and refunds',
      onRefresh: _refresh,
      brandHeader: const BrandHero(
        icon: LucideIcons.credit_card,
        eyebrow: 'Your account',
        title: 'Payments and refunds',
        subtitle: 'What you paid for each order, and any refunds.',
      ),
      children: [
        PbCard(
          padded: false,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: SegmentedControl<String>(
              semanticLabel: 'Payment status',
              segments: [for (final (value, label, _) in _filters) Segment(value, label)],
              value: _filter,
              onChanged: (value) => setState(() {
                _filter = value;
                _pages = 1;
              }),
            ),
          ),
        ),
        SmoothSwitcher(child: content),
        if (hasNext || fetchingNext)
          Center(child: PbButton(label: 'Show older', variant: ButtonVariant.plain, loading: fetchingNext, onPressed: () => setState(() => _pages++))),
      ],
    );
  }
}

const _rowPadding = 16.0;
const _tile = 40.0;
const _gap = 12.0;

/// Status tile · shop + amount · ref and date · payment and refund pills · chevron when it opens an order.
class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.item, required this.separator, this.onPressed});
  final Json item;
  final bool separator;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final orderId = _str(item['order_id']);
    final refundStatus = _str(item['refund_status']);
    final payment = paymentBadge(item['status']);
    final refund = refundStatus != null ? refundBadge(refundStatus) : null;
    final tile = paymentTile(item['status'], refundStatus);
    final amount = formatPrice(item['amount'] ?? item['total_amount']);
    final title = _str(item['vendor_name']) ?? 'Payment';
    final date = formatDateTimeOf(_str(item['created_at']));
    final ref = orderId != null ? orderRef(orderId) : null;
    final label = [title, amount, payment.label, refund?.label, if (ref != null) 'order $ref', date].whereType<String>().join(', ');

    Widget content(bool pressed) => ColoredBox(
          color: pressed ? p.surfaceSunken : p.surface,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _rowPadding, vertical: 14),
              child: Row(children: [
                IconTile(tile.icon, tone: tile.tone, size: _tile),
                const SizedBox(width: _gap),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: PbText(title, variant: TextVariant.bodyStrong, maxLines: 1)),
                      const SizedBox(width: 10),
                      PbText(amount, variant: TextVariant.bodyStrong, tabular: true),
                    ]),
                    if (ref != null || date != null) ...[
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(children: [
                          if (ref != null) TextSpan(text: ref, style: PbText.styleOf(context, TextVariant.mono, color: p.textSecondary)),
                          if (date != null) TextSpan(text: '${ref != null ? ' · ' : ''}$date'),
                        ]),
                        style: PbText.styleOf(context, TextVariant.footnote, color: p.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 7),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      Pill(label: payment.label, tone: payment.tone),
                      if (refund != null) Pill(label: refund.label, tone: refund.tone),
                    ]),
                  ]),
                ),
                if (onPressed != null) ...[const SizedBox(width: _gap), Icon(LucideIcons.chevron_right, size: 18, color: p.textTertiary)],
              ]),
            ),
            if (separator) Container(height: 0.6, margin: const EdgeInsets.only(left: _rowPadding + _tile + _gap), color: p.border),
          ]),
        );

    if (onPressed == null) return Semantics(container: true, label: label, excludeSemantics: true, child: content(false));
    return Pressable(
      semanticLabel: label,
      semanticHint: 'Opens the order',
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed!();
      },
      builder: (context, pressed) => content(pressed),
    );
  }
}
