import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/orders/common.dart';
import '../../features/orders/notifications_bell.dart';
import '../../ui/ui.dart';
import 'orders/order_format.dart';
import '../../features/orders/orders_data.dart' show ordersRevisionProvider;

/// A search looks through this many pages at most (the newest 1,000 payments).
const _pageSize = 50, _searchPages = 20;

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

/// The Orders page's sorts. The API lists the newest first; the others load the older payments too and sort here.
const _sorts = [
  ('newest', 'Newest first', 'Newest'),
  ('oldest', 'Oldest first', 'Oldest'),
  ('price_high', 'Amount: high to low', 'Highest'),
  ('price_low', 'Amount: low to high', 'Lowest'),
];

/// [items], newest first as the API sends them, in the order of one of [_sorts]; equal amounts stay newest first.
List<Json> sortPayments(List<Json> items, String sort) {
  if (sort == 'newest') return items;
  if (sort == 'oldest') return items.reversed.toList();
  double amount(Json item) => asDouble(item['amount'] ?? item['total_amount']) ?? 0;
  final sign = sort == 'price_high' ? -1 : 1;
  final order = [for (var i = 0; i < items.length; i++) i]
    ..sort((a, b) {
      final by = sign * amount(items[a]).compareTo(amount(items[b]));
      return by != 0 ? by : a - b;
    });
  return [for (final i in order) items[i]];
}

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

/// Whether a payment is what [search] asks for: every word of it in the shop's name, the order number, the payment ID,
/// the amount, the status or the date. The long IDs, which the list doesn't show, count only for a long piece of one:
/// "108" is an amount, not three digits somewhere inside an ID.
bool paymentMatches(Json item, String search) {
  final refund = _str(item['refund_status']);
  final amount = formatPrice(item['amount'] ?? item['total_amount']);
  final text = [
    _str(item['vendor_name']),
    if (_str(item['order_id']) case final id?) orderRef(id),
    amount,
    amount.replaceAll(',', ''),
    paymentBadge(item['status']).label,
    if (refund != null) refundBadge(refund).label,
    formatDateTimeOf(_str(item['created_at'])),
  ].whereType<String>().join(' ').toLowerCase();
  final ids = '${item['order_id'] ?? ''} ${item['razorpay_payment_id'] ?? ''}'.toLowerCase();
  return search.toLowerCase().split(RegExp(r'\s+')).every((word) => text.contains(word) || (word.length >= 8 && ids.contains(word)));
}

/// Payments and refunds (the Payments tab): the search and the status filter, then the payments. Tapping one opens its
/// details. The API has no search, so while searching the older pages load too and the matches are picked here.
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});

  @override
  ConsumerState<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends ConsumerState<PaymentsScreen> {
  final _searchText = TextEditingController();
  Timer? _debounce;
  String _search = '';
  String _filter = 'all';
  String _sort = 'newest';
  int _pages = 1;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchText.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted && text.trim() != _search) setState(() => _search = text.trim());
    });
  }

  String? get _status => _filters.firstWhere((f) => f.$1 == _filter).$3;

  void _openSort() {
    showPbSheet<void>(
      context,
      title: 'Sort payments',
      cancelLabel: 'Close',
      builder: (sheetContext) => ListSection(children: [
        for (final (value, label, _) in _sorts)
          ListRow(
            title: label,
            selected: _sort == value,
            onPressed: () {
              if (_sort != value) setState(() => _sort = value);
              Navigator.of(sheetContext).pop();
            },
          ),
      ]),
    );
  }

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
    final loaded = uniquePayments(pages.expand((page) => page.items));
    final searching = _search.isNotEmpty;
    final sorted = _sort != 'newest';
    final items = sortPayments(searching ? loaded.where((item) => paymentMatches(item, _search)).toList() : loaded, _sort);
    final (_, sortLabel, sortShort) = _sorts.firstWhere((s) => s.$1 == _sort);
    final first = queries.first;
    final fetchingNext = queries.length > 1 && queries.last.value == null && queries.last.isLoading;
    final hasNext = !fetchingNext && hasMorePages(pages, _pageSize, knownTotal: false);
    // A search or another order goes on through the older payments by itself.
    final lookingFurther = (searching || sorted) && (fetchingNext || (hasNext && !queries.last.hasError && _pages < _searchPages));
    if (lookingFurther && !fetchingNext) {
      final next = _pages + 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (_search.isNotEmpty || _sort != 'newest') && _pages == next - 1) setState(() => _pages = next);
      });
    }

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
    } else if (lookingFurther && (items.isEmpty || sorted)) {
      // In another order the first row can still come from an older page.
      content = const SkeletonRows(key: ValueKey('looking'), count: 3, withLeading: true);
    } else if (items.isEmpty && searching) {
      content = EmptyState(
        key: ValueKey('none-$_filter-$_search'),
        icon: LucideIcons.search_x,
        title: 'No payments match “$_search”.',
        message: _filter == 'all' ? 'Try a shop name, an amount or an order number like #6E6488.' : 'Only ${_filters.firstWhere((f) => f.$1 == _filter).$2.toLowerCase()} payments are shown.',
        actionLabel: _filter == 'all' ? null : 'Search all payments',
        onAction: _filter == 'all' ? null : () => setState(() {
          _filter = 'all';
          _pages = 1;
        }),
      );
    } else if (items.isEmpty) {
      content = EmptyState(
        key: ValueKey('empty-$_filter'),
        icon: _filter == 'refunded' ? LucideIcons.rotate_ccw : LucideIcons.receipt_indian_rupee,
        title: _emptyTitles[_filter]!,
        message: _filter == 'all' ? 'Payments for your orders show up here.' : null,
      );
    } else {
      content = ListSection(key: ValueKey('list-$_filter-$_sort'), footer: refundTiming, children: [
        for (var i = 0; i < items.length; i++)
          StaggeredIn(
            key: ValueKey(_str(items[i]['id']) ?? _str(items[i]['payment_id']) ?? '$i'),
            index: i,
            child: _PaymentRow(
              item: items[i],
              separator: i < items.length - 1,
              onPressed: _str(items[i]['id']) == null ? null : () => context.push('/payments/${Uri.encodeComponent(_str(items[i]['id'])!)}', extra: items[i]),
            ),
          ),
      ]);
    }

    return PbScreen(
      navBar: NavBarStyle.none,
      title: 'Payments',
      onRefresh: _refresh,
      header: const PageHeader(title: 'Payments', back: false, subtitle: 'What you paid, and any refunds.', actions: [NotificationsBell()]),
      children: [
        Padding(
          padding: context.gutter,
          // As on Orders: the search and the sort side by side; stacked when large text leaves no room.
          child: Builder(builder: (context) {
            final search = SearchField(controller: _searchText, placeholder: 'Search payments', onChanged: _onSearch);
            final sort = BrandChip(
              icon: LucideIcons.arrow_down_up,
              trailingIcon: LucideIcons.chevron_down,
              label: sortShort,
              toolbar: true,
              semanticLabel: 'Sorted ${sortLabel.toLowerCase()}. Change',
              onPressed: _openSort,
            );
            if (MediaQuery.textScalerOf(context).scale(10) > 13) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: sort)]);
            }
            return Row(children: [Expanded(child: search), const SizedBox(width: 8), sort]);
          }),
        ),
        SegmentBar<String>(
          semanticLabel: 'Payment status',
          segments: [for (final (value, label, _) in _filters) Segment(value, label)],
          value: _filter,
          onChanged: (value) => setState(() {
            _filter = value;
            _pages = 1;
          }),
        ),
        SmoothSwitcher(child: content),
        if (hasNext || fetchingNext)
          Center(child: PbButton(label: 'Show older', variant: ButtonVariant.plain, loading: fetchingNext, onPressed: () => setState(() => _pages++))),
      ],
    );
  }
}

const _tile = 40.0;
const _gap = 12.0;

/// Status tile · shop + amount · ref and date · payment and refund pills · chevron when it opens.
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
              padding: EdgeInsets.symmetric(horizontal: context.design.listRow.paddingX, vertical: 14),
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
                if (onPressed != null) ...[const SizedBox(width: _gap), const RowChevron()],
              ]),
            ),
            if (separator) Container(height: 0.6, margin: EdgeInsets.only(left: context.design.listRow.paddingX + _tile + _gap), color: p.border),
          ]),
        );

    if (onPressed == null) return Semantics(container: true, label: label, excludeSemantics: true, child: content(false));
    return Pressable(
      semanticLabel: label,
      semanticHint: 'Opens the payment',
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed!();
      },
      builder: (context, pressed) => content(pressed),
    );
  }
}
