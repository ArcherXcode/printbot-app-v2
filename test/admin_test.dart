import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/api_client.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/auth/token_store.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/admin/admin_customer.dart';
import 'package:printbot/screens/admin/admin_shop.dart';
import 'package:printbot/screens/admin/coupons.dart';
import 'package:printbot/screens/admin/customers.dart';
import 'package:printbot/screens/admin/money.dart';
import 'package:printbot/screens/admin/more.dart';
import 'package:printbot/screens/admin/shops.dart';
import 'package:printbot/screens/admin/admin_order.dart';
import 'package:printbot/screens/admin/admin_ticket.dart';
import 'package:printbot/screens/admin/all_orders.dart';
import 'package:printbot/screens/admin/audit.dart';
import 'package:printbot/screens/admin/data/admin_api.dart';
import 'package:printbot/screens/admin/data/admin_format.dart';
import 'package:printbot/screens/admin/data/badges.dart';
import 'package:printbot/features/fees/fees.dart';
import 'package:printbot/screens/admin/data/order_helpers.dart';
import 'package:printbot/screens/admin/data/paged_query.dart';
import 'package:printbot/screens/admin/fees.dart';
import 'package:printbot/screens/admin/overview.dart';
import 'package:printbot/screens/admin/system.dart';
import 'package:printbot/screens/admin/tickets.dart';
import 'package:printbot/features/coupons/coupons.dart';
import 'package:printbot/data/models.dart' show cleanCouponCode;
import 'package:printbot/ui/ui.dart';

PageOf<Json> _page(int page, int count, int total, {int limit = 2}) =>
    PageOf(items: [for (var i = 0; i < count; i++) {'id': 'p$page-$i'}], page: page, limit: limit, total: total);

void main() {
  _screenTests();

  group('admin formats (lib/format.ts)', () {
    test('money: two decimals, Indian grouping', () {
      expect(formatMoneyFixed(240), '₹240.00');
      expect(formatMoneyFixed('123456.5'), '₹1,23,456.50');
      expect(formatMoneyFixed(null), '—');
      expect(formatMoneyFixed('abc'), '—');
    });

    test('compact money for half-width stat cards', () {
      expect(formatMoneyCompact(30400), '₹30,400.00');
      expect(formatMoneyCompact(120000), '₹1.20L');
      expect(formatMoneyCompact(25000000), '₹2.50Cr');
      expect(formatMoneyCompact(null), '—');
    });

    test('admin dates: "24 Oct 2026, 15:42", short rows, en-IN months', () {
      final date = DateTime(2026, 10, 24, 15, 42);
      expect(formatAdminDateTime(date), '24 Oct 2026, 15:42');
      expect(formatAdminDateTime(DateTime(2026, 9, 3, 9, 5)), '3 Sept 2026, 09:05');
      expect(formatAdminDateTime(null), isNull);
      expect(formatAdminShort(date, now: DateTime(2026, 10, 24, 20)), '15:42');
      expect(formatAdminShort(date, now: DateTime(2026, 10, 25, 1)), '24 Oct, 15:42');
      expect(formatAdminShort('not a date'), '');
      expect(formatDate(date), '24 Oct 2026');
    });

    test('relative time and the customer date after a day', () {
      final now = DateTime(2026, 10, 24, 15, 42);
      expect(relativeTime(now.subtract(const Duration(seconds: 20)), now: now), 'Just now');
      expect(relativeTime(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
      expect(relativeTime(now.subtract(const Duration(hours: 3)), now: now), '3 h ago');
      expect(relativeTime(DateTime(2026, 10, 20, 15, 4), now: now), '20 Oct, 3:04\u202Fpm');
    });

    test('refs, names and masks', () {
      expect(orderRef('a1b2c3d4-e5f6-7788-99aa-bbccdd3b73b1'), '#3B73B1');
      expect(orderRef('ab1'), '#AB1');
      expect(orderRef(null), '#——————');
      expect(pluralize(1, 'order'), '1 order');
      expect(pluralize(3.0, 'order'), '3 orders');
      expect(personName('Ananya', null), 'Ananya');
      expect(personName(null, null, 'ananya_r'), 'ananya_r');
      expect(personName('', '', ''), 'Unknown');
      expect(maskTail('22AAAAA0000A1Z5'), '••••••••A1Z5');
      expect(maskTail('ABCD'), 'ABCD');
      expect(maskTail(null), isNull);
      expect(joinAddress(['12 MG Road', null, ' ', 'Pune']), '12 MG Road, Pune');
      expect(sentenceCase('payment_failed'), 'Payment failed');
      expect(jsNumber(2.0), '2');
      expect(jsNumber(2.36), '2.36');
    });
  });

  group('badges (lib/status/badges.ts)', () {
    test('payout status wins when it says more', () {
      expect(payoutBadge('pending', 'manual_required'), (label: 'Pay manually', tone: StatusTone.warning));
      expect(payoutBadge('processing', 'unknown'), (label: 'Outcome unknown', tone: StatusTone.warning));
      expect(payoutBadge('completed', null), (label: 'Paid', tone: StatusTone.success));
      expect(payoutBadge('weird_state'), (label: 'Weird state', tone: StatusTone.neutral));
    });

    test('other tables', () {
      expect(refundBadge('rejected'), (label: 'Refund declined', tone: StatusTone.neutral));
      expect(shopBadge('pending').label, 'Pending review');
      expect(accountBadge(null).label, 'Active');
      expect(ticketBadge('waiting_user').label, 'Waiting for customer');
      expect(couponBadge('used_up').label, 'Used up');
      expect(paymentBadge('captured').label, 'Paid');
    });

    test('audit actions and reason codes in plain words', () {
      expect(auditActionLabel('order.release_payout_hold'), 'Let held order into payouts');
      expect(auditActionLabel('vendor.update_hours'), 'Vendor update hours');
      expect(plainReason('AUTO_REFUND_DUPLICATE_PAYMENT'), 'Duplicate payment');
      expect(plainReason('SHOP_REJECTED'), 'Shop rejected');
      expect(plainReason('Customer asked'), 'Customer asked');
    });

    test('a payout can be marked as paid only when nobody else is paying it', () {
      expect(payoutBlocked({'status': 'pending', 'payout_status': 'manual_required'}), isNull);
      expect(payoutBlocked({'status': 'failed', 'payout_status': 'failed'}), isNull);
      expect(payoutBlocked({'status': 'pending'}), isNull);
      expect(payoutBlocked({'status': 'processing'}), contains('RazorpayX is sending'));
      expect(payoutBlocked({'status': 'processing', 'payout_status': 'manual_required', 'approval': 'approved'}), isNull);
      expect(payoutBlocked({'status': 'processing', 'payout_status': 'manual_required', 'approval': 'held'}), contains('on hold'));
      expect(payoutHeld({'status': 'completed', 'approval': 'held'}), isFalse);
      expect(payoutBlocked({'status': 'processing', 'payout_status': 'unknown'}), contains("didn't answer"));
    });
  });

  group('fees (lib/fees/fees.ts, FeeBreakdown.tsx)', () {
    test('earnings with the API rounding', () {
      final e = computeEarnings(100, const FeeRates(gstPercent: 18, gatewayFeePercent: 2, commissionPercent: 5));
      expect(e.gatewayFee, 2.36);
      expect(e.payoutAmount, 97.64);
      expect(e.commission, 4.88);
      expect(e.commissionGst, 0.88);
      expect(e.vendorEarning, 91.88);
      expect(e.gstIncluded, 15.25);
    });

    test('percent text and the edit form reader', () {
      expect(formatPercent(2), '2%');
      expect(formatPercent('2.36'), '2.36%');
      expect(formatPercent(null), '—');
      expect(readPercent('2.5', 10), 2.5);
      expect(readPercent('18%', 28), 18);
      expect(readPercent('2.', 10), 2);
      expect(readPercent('29', 28), isNull);
      expect(readPercent('abc', 28), isNull);
      expect(cycleLabel(15), 'Every 15 days');
      expect(cycleLabel('x'), 'Weekly');
    });

    test("an order's earning lines with a shop's offer", () {
      final lines = earningsLines(
        EarningsFigures.fromOrder({'gst_included': 13.73, 'gateway_fee': 2.12, 'payout_amount': 87.88, 'commission': 4.39, 'commission_gst': 0.79, 'vendor_earning': 82.7}, '90.00'),
        const BreakdownRates(commissionPercent: 5, cycle: 7),
        totalLabel: 'Customer paid',
        resultLabel: 'Shop receives',
        offer: orderOffer({'coupon': {'code': 'SAVE10', 'funded_by': 'shop', 'discount': 10}, 'subtotal': 100}),
      );
      expect(lines.map((line) => line.key), ['price', 'offer', 'total', 'gst', 'gateway', 'payout', 'commission', 'commission_gst', 'receive']);
      expect(lines[1].label, 'Your offer SAVE10');
      expect(lines[3].label, 'GST inside the price');
      expect(lines[4].hint, 'Payment gateway fee, with GST');
      expect(lines[6].hint, '5% of the payout amount (weekly payouts)');
      expect(signedAmount(lines[1].amount, lines[1].kind, formatMoneyFixed), '−₹10.00');
      expect(lines.last.amount, 82.7);
    });

    test('where the money is', () {
      expect(earningNote({'status': 'COMPLETED', 'earnings': {'vendor_earning': 91.88}}, shop: false, format: formatMoneyFixed).text, "Included in the shop's next payout.");
      final held = earningNote({'status': 'COMPLETED', 'earnings': {'payout_hold': 'Payment dispute open'}}, shop: false, format: formatMoneyFixed);
      expect(held.hold?.title, 'On hold');
      expect(held.hold?.text, "Payment dispute open. Kept out of payouts until it's sorted out.");
      expect(earningNote({'status': 'REFUNDED', 'earnings': {}}, shop: false, format: formatMoneyFixed).nothing, isTrue);
      expect(earningNote({'status': 'REFUNDED', 'earnings': {'settlement_id': 's1', 'vendor_earning': 50}}, shop: false, format: formatMoneyFixed).text, "Refunded after it was paid out, so ₹50.00 comes off the shop's next payout.");
    });

    test('payout breakdown text for the action sheet', () {
      final text = payoutSummaryText({'gross_amount': 1000, 'order_count': 4, 'gateway_fee': 23.6, 'commission': 48.82, 'commission_gst': 8.79, 'adjustments': -50, 'amount': 868.79, 'payout_cycle': 7}, formatMoneyFixed);
      expect(text!.split('\n'), [
        'Sales: ₹1,000.00',
        'Payment processing: −₹23.60',
        'PrintBot commission: −₹48.82',
        'GST on commission: −₹8.79',
        'Refunds taken back: −₹50.00',
        'Payout: ₹868.79',
      ]);
      expect(payoutSummaryText({'amount': 10}, formatMoneyFixed), isNull);
    });

    test('the edit form starts from the stored settings', () {
      final draft = feeDraftFrom({
        'gst_percent': 18,
        'gateway_fee_percent': 2,
        'cycles': [
          {'days': 1, 'commission_percent': 8},
          {'days': 30, 'commission_percent': 3.5},
        ],
        'settings': {
          'gst_percent': 18,
          'gateway_fee_percent': 2.0,
          'commission_percent': {'7': 5},
        },
      });
      expect(draft, {'gst': '18', 'gateway': '2', '1': '8', '7': '5', '15': '', '30': '3.5'});
    });
  });

  group('orders', () {
    test('page selection and item settings in words', () {
      expect(describePageSelection('all', 12), 'All 12 pages');
      expect(describePageSelection('1-3,5', 12), 'Pages 1–3, 5 · 4 of 12 pages');
      expect(describePageSelection('20', 12), 'Check the pages');
      expect(describePageSelection('2-4', null), 'Pages 2–4');
      expect(formatPageSelection([1, 2, 3, 7, 9, 10], 12), '1-3,7,9-10');
      expect(
        describeItemSettings({'page_size': 'A4', 'color': 'color', 'sides': 'double', 'copies': 2, 'page_selection': 'all', 'binding_type': 'spiral_binding'}, 4, true),
        ['A4', 'Colour', 'All 4 pages', 'Both sides', 'Spiral Binding', '2 copies'],
      );
      expect(describeItemSettings({'photo_size': 'passport_size', 'photo_finish': 'matte'}, null, false), ['Passport Size', 'Matte', '1 copy']);
    });

    test('deadline, refund rules and the payout hold', () {
      expect(orderDeadline({'created_at': '2026-10-24T10:00:00Z'}), DateTime.parse('2026-10-25T10:00:00Z').toLocal());
      expect(orderDeadline({'created_at': '2026-10-24T10:00:00Z', 'expiry_at': '2026-10-24T18:00:00Z'}), DateTime.parse('2026-10-24T18:00:00Z').toLocal());
      expect(isRefundable({'status': 'COMPLETED', 'payment': {'status': 'paid'}}), isTrue);
      expect(isRefundable({'status': 'COMPLETED', 'payment': {'status': 'paid'}, 'refund': {'status': 'processed'}}), isFalse);
      expect(isRefundable({'status': 'EXPIRED', 'refund': {'status': 'rejected'}}), isTrue);
      expect(isRefundable({'status': 'REFUNDED'}), isFalse);
      expect(payoutHold({'status': 'COMPLETED', 'earnings': {'payout_hold': ' Payment dispute open '}}), 'Payment dispute open');
      expect(payoutHold({'status': 'REFUNDED', 'earnings': {'payout_hold': 'Payment dispute open'}}), isNull);
      expect(holdBannerText('Payment dispute open.. ', paidOut: false), "Payment dispute open. The shop isn't paid for this order until you lift the hold.");
      expect(holdBannerText('Refund made at Razorpay', paidOut: true), 'Refund made at Razorpay.');
      expect(cancellationSentence({'cancelled_by': 'vendor', 'cancellation_reason': 'Printer jam'}), "The shop couldn't print it: Printer jam");
      expect(serviceLabel('HARD_BINDING'), 'Hard binding');
      expect(serviceLabel(null), 'Print order');
      expect(isFinalOrderStatus('uncollected'), isTrue);
    });

    test('period filter starts at local midnight', () {
      final now = DateTime(2026, 10, 24, 15, 42);
      expect(periodStart('any', now), isNull);
      expect(periodStart('today', now), DateTime(2026, 10, 24).toUtc().toIso8601String());
      expect(periodStart('7d', now), DateTime(2026, 10, 18).toUtc().toIso8601String());
      expect(periodStart('30d', now), DateTime(2026, 9, 25).toUtc().toIso8601String());
    });
  });

  group('overview', () {
    test('KPIs fall back to the summary and the revenue graph', () {
      final kpis = overviewKpis({
        'summary': {'today_revenue': '1200.50', 'monthly_revenue': 30000, 'today_orders': 7, 'approved_vendors': 12, 'total_users': 340},
        'graphs': {
          'revenue_last_30_days': [for (var day = 1; day <= 10; day++) {'date': '2026-10-$day', 'amount': 100}],
        },
      });
      expect(kpis.gmvToday, 1200.5);
      expect(kpis.gmv7d, 700);
      expect(kpis.gmv30d, 30000);
      expect(kpis.activeShops, 12);
      final fromKpis = overviewKpis({'summary': {}, 'kpis': {'gmv_today': 5, 'gmv_7d': 50, 'customers': 9}});
      expect((fromKpis.gmvToday, fromKpis.gmv7d, fromKpis.customers), (5.0, 50.0, 9.0));
    });

    test('needs attention lists only counts above zero, held orders included', () {
      expect(attentionCounts({'attention': {'pending_vendors': 2, 'failed_refunds': 0, 'held_orders': '3', 'open_tickets': null}}), [('pending_vendors', 2), ('held_orders', 3)]);
      expect(attentionCounts({'summary': {'pending_refunds': 4}}), [('pending_refunds', 4)]);
    });
  });

  group('support, audit, system, coupons', () {
    test('ticket status messages, order and tints', () {
      expect(ticketStatusChange('[status:resolved] Reprinted for free'), (label: 'Resolved', note: 'Reprinted for free'));
      expect(ticketStatusChange('Hello'), isNull);
      expect(ticketSenderLabel('admin'), 'PrintBot support');
      expect(priorityTone('critical'), TileTone.danger);
      final sorted = sortTickets([
        {'id': 'a', 'created_at': '2026-10-01T00:00:00Z'},
        {'id': 'b', 'created_at': '2026-09-01T00:00:00Z', 'last_message_at': '2026-10-05T00:00:00Z'},
      ]);
      expect(sorted.map((t) => t['id']), ['b', 'a']);
      expect(nextTicketStatuses['closed'], ['reopened']);
    });

    test('audit targets and tints', () {
      expect(auditTarget({'target_type': 'order', 'target_id': 'a1b2c3d4e5f6'}), 'Order #D4E5F6');
      expect(auditTarget({'target_type': 'settings', 'target_id': 'fees'}), 'Shop fees');
      expect(auditTarget({'target_type': 'coupon', 'target_id': 'c-123456789', 'details': '{"code":"SAVE20"}'}), 'Coupon SAVE20');
      expect(auditTarget({'target_type': 'vendor', 'target_id': 'v-abcdef123'}), 'Shop …def123');
      expect(auditActionTone('settlement.mark_paid'), TileTone.success);
      expect(auditActionTone('vendor.suspend'), TileTone.danger);
      expect(auditActionTone('refund.retry'), TileTone.warning);
      expect(auditCouponCode({'details': {'code': ''}}), isNull);
    });

    test('system headline counts failing checks', () {
      expect(systemHeadline(null), 'System health');
      expect(systemHeadline({'status': 'ok', 'database': {'ok': true}, 'redis': {'ok': true}, 'workers': {'expiry': {'ok': true}}}), 'All systems healthy');
      expect(failingChecks({'status': 'degraded', 'database': {'ok': false}, 'redis': {'ok': true}, 'workers': {'expiry': {'ok': false}}}), 3);
    });

    test('coupon facts and form readers', () {
      expect(
        couponFacts({'uses': 3, 'usage_limit': 100, 'discount_total': 120, 'listed': false, 'status': 'active', 'ends_at': DateTime(2026, 12, 31, 23, 59).toIso8601String()}, formatMoneyFixed),
        '3 uses of 100 · ₹120.00 given · Code only · Ends 31 Dec 2026',
      );
      expect(couponFacts({'uses': 1, 'discount_total': 0, 'listed': true, 'status': 'ended'}, formatMoneyFixed), '1 use');
      expect(readAmount('₹20'), 20);
      expect(readAmount('12.5%'), 12.5);
      expect(readAmount('1234567'), isNull);
      expect(readCount('10'), 10);
      expect(cleanCouponCode('save 20!'), 'SAVE20');
      final from = DateTime(2026, 10, 24, 15);
      expect(endsAt(EndChoice.monthEnd, from), DateTime(2026, 10, 31, 23, 59, 59, 999));
      expect(endsAt(EndChoice.none, from), isNull);
      expect(startsAt(StartChoice.keep), isNull);
      expect(startsAt(StartChoice.nextMonth, from), DateTime(2026, 11, 1));
    });
  });

  group('paged admin lists', () {
    test('the query sends page, limit (at most 100) and trimmed filters', () {
      expect(AdminApi.pageQuery(2, 500, {'q': ' 3B73B1 ', 'status': null, 'held': 'true', 'from': ''}), {'page': 2, 'limit': 100, 'q': '3B73B1', 'held': 'true'});
    });

    test('pages append, ids appear once, and it stops on a short page', () async {
      final query = PagedQuery(pageSize: 2);
      query.setQuery('all', (page, limit) async => page == 1
          ? PageOf(items: [{'id': 'a'}, {'id': 'b'}], page: 1, limit: 2, total: 3)
          : PageOf(items: [{'id': 'b'}, {'id': 'c'}], page: 2, limit: 2, total: 3));
      expect(query.isLoading, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(query.items.map((i) => i['id']), ['a', 'b']);
      expect(query.hasNextPage, isTrue);
      await query.loadMore();
      expect(query.items.map((i) => i['id']), ['a', 'b', 'c']);
      expect(query.hasNextPage, isFalse);
      query.dispose();
    });

    test('new filters keep the old rows until they load, and late answers are dropped', () async {
      final query = PagedQuery(pageSize: 2);
      query.setQuery('all', (page, limit) async => _page(1, 2, 10));
      await Future<void>.delayed(Duration.zero);
      final slow = Future<void>.delayed(const Duration(milliseconds: 30));
      query.setQuery('pending', (page, limit) async {
        await slow;
        return _page(9, 1, 1);
      });
      expect(query.isLoading, isFalse);
      expect(query.items, hasLength(2));
      query.setQuery('approved', (page, limit) async => _page(5, 2, 2));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(query.items.first['id'], 'p5-0');
      expect(query.total, 2);
      query.dispose();
    });

    test('a failed first load shows the error; the same key is not fetched twice', () async {
      var calls = 0;
      final query = PagedQuery(pageSize: 2);
      Future<PageOf<Json>> failing(int page, int limit) async {
        calls++;
        throw StateError('offline');
      }

      query.setQuery('all', failing);
      query.setQuery('all', failing);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(query.isError, isTrue);
      expect(query.isLoading, isFalse);
      query.dispose();
    });
  });
}


// ---------------------------------------------------------------------------------------------------------------
// Screens against a fake API: every admin screen builds without layout errors, and the reason sheets work end to end.

class _Hooks implements SessionHooks {
  @override
  String? get accessToken => null;
  @override
  void onAccessToken(String token) {}
  @override
  void onSessionExpired() {}
}

class _AdminSession extends SessionController {
  @override
  SessionState build() => const SessionState(
        status: SessionStatus.signedIn,
        role: Role.admin,
        user: {'id': 'admin1', 'first_name': 'Meera', 'last_name': 'Iyer', 'username': 'meera', 'email': 'meera@printbot.cloud'},
      );
}

PageOf<Json> _list(List<Json> items) => PageOf(items: items, page: 1, limit: 30, total: items.length);

class _FakeAdminApi extends AdminApi {
  _FakeAdminApi() : super(ApiClient(tokens: TokenStore(), session: _Hooks()));

  final calls = <String>[];

  static final _order = <String, dynamic>{
    'id': 'ord-0001-3b73b1',
    'status': 'COMPLETED',
    'total_price': '240.00',
    'subtotal': 260,
    'discount': 20,
    'coupon': {'code': 'SAVE20', 'funded_by': 'platform', 'discount': 20},
    'created_at': '2026-10-24T10:12:00Z',
    'accepted_at': '2026-10-24T10:15:00Z',
    'printing_at': '2026-10-24T10:20:00Z',
    'ready_at': '2026-10-24T10:30:00Z',
    'completed_at': '2026-10-24T11:00:00Z',
    'service_type': 'NORMAL_PRINT',
    'vendor': {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'address_line_1': '12 MG Road', 'city': 'Pune', 'phone_contact': '+919800000000'},
    'customer': {'id': 'u1', 'first_name': 'Ananya', 'last_name': 'Rao', 'phone': '+919811111111'},
    'payment': {'status': 'paid', 'amount': 240, 'razorpay_order_id': 'order_N4xYz'},
    'earnings': {
      'commission_percent': 5,
      'payout_cycle': 7,
      'gst_included': 36.61,
      'gateway_fee': 5.66,
      'payout_amount': 254.34,
      'commission': 12.72,
      'commission_gst': 2.29,
      'vendor_earning': 239.33,
      'offer_discount': 20,
      'payout_hold': 'Payment dispute open',
    },
    'items': [
      {'id': 'i1', 'type': 'document', 'original_name': 'Thesis.pdf', 'page_count': 12, 'settings': {'page_size': 'A4', 'color': 'bw', 'copies': 2, 'notes': 'Staple it'}},
      {'id': 'i2', 'type': 'document', 'sealed': true},
    ],
    'stationery_items': [{'id': 's1', 'name': 'Blue pen', 'quantity': 2, 'line_total': 20}],
    'invoices': [{'id': 'inv1', 'kind': 'sale', 'number': 'SX/26-27/0001', 'issued_at': '2026-10-24T11:00:00Z', 'total': 240}],
  };

  @override
  Future<Json> dashboard() async => {
        'summary': {'today_orders': 7, 'today_revenue': 1680, 'monthly_revenue': 48000, 'total_vendors': 14, 'approved_vendors': 12, 'total_users': 340, 'pending_refunds': 1},
        'attention': {'pending_vendors': 2, 'failed_refunds': 1, 'pending_refunds': 1, 'payouts_manual': 1, 'open_tickets': 3, 'overdue_orders': 1, 'held_orders': 2},
        'kpis': {'gmv_today': 1680, 'gmv_7d': 12000, 'gmv_30d': 148000, 'orders_today': 7, 'active_vendors': 12, 'customers': 340},
        'graphs': {
          'orders_last_30_days': [for (var d = 1; d <= 30; d++) {'date': '2026-10-${d.toString().padLeft(2, '0')}', 'count': d % 5}],
          'revenue_last_30_days': [for (var d = 1; d <= 30; d++) {'date': '2026-10-${d.toString().padLeft(2, '0')}', 'amount': d * 100}],
          'top_vendors_last_30_days': [{'vendor_id': 'v1', 'business_legal_name': 'Sharma Xerox', 'orders_count': 40, 'revenue': 9600}],
        },
      };

  @override
  Future<void> approveShop(String vendorId) async => calls.add('approve $vendorId');

  @override
  Future<void> markPayoutPaid(String settlementId, {required String reference, String? note}) async => calls.add('paid $settlementId $reference');

  @override
  Future<Json> createCoupon(Json payload) async {
    calls.add('create ${payload['code']} ${payload['discount_type']} ${payload['discount_value']}');
    return {'code': payload['code'], 'summary': '15% off'};
  }

  @override
  Future<PageOf<Json>> shops(int page, int limit, {String? q, String? status}) async {
    calls.add('shops ${status ?? 'all'}');
    return _list([
        {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'city': 'Pune', 'username': 'sharma', 'status': 'pending'},
        {'id': 'v2', 'business_legal_name': 'Print Hub', 'city': 'Mumbai', 'status': 'approved', 'orders_30d': 40, 'gmv_30d': 9600},
      ]);
  }

  @override
  Future<Json> shop(String vendorId) async => {
        'id': vendorId,
        'business_legal_name': 'Sharma Xerox',
        'status': 'approved',
        'city': 'Pune',
        'username': 'sharma',
        'created_at': '2026-01-04T10:00:00Z',
        'gstin': '27AAPFU0939F1ZV',
        'pan_number': 'AAPFU0939F',
        'opening_time': '09:00:00',
        'closing_time': '21:00:00',
        'is_open': 1,
        'phone_contact': '+919800000000',
        'email_contact': 'shop@example.com',
        'address_line_1': '12 MG Road',
        'latitude': '18.52',
        'longitude': '73.85',
        'bank_account_holder_name': 'Sharma Xerox',
        'bank_account_number_masked': 'XXXXXX4321',
        'bank_ifsc_code': 'HDFC0001234',
        'settlement_period': 7,
        'stats': {'orders_total': 120, 'orders_30d': 40, 'gmv_30d': 160000, 'refunds_30d': 1, 'avg_turnaround_minutes': 18.4, 'rating': 4.6, 'rating_count': 22},
        'owner': {'id': 'u9', 'username': 'sharma', 'status': 'active'},
        'recent_orders': [_order],
      };

  @override
  Future<PageOf<Json>> orders(int page, int limit, {String? q, String? status, String? vendorId, String? userId, String? from, bool overdue = false, bool held = false}) async =>
      _list([
        if (overdue) {'id': 'ord-0009-late99', 'status': 'PAID', 'total_price': 60, 'customer_name': 'Late order', 'created_at': '2026-10-20T09:00:00Z'},
        {'id': 'ord-0001-3b73b1', 'status': 'PAID', 'total_price': 240, 'service_type': 'NORMAL_PRINT', 'created_at': '2026-10-24T10:12:00Z', 'vendor_name': 'Sharma Xerox', 'customer_name': 'Ananya Rao', 'item_count': 2},
        {'id': 'ord-0002-aa11bb', 'status': 'REFUNDED', 'refund_status': 'failed', 'total_price': 90, 'service_type': 'PASSPORT_PHOTOS', 'created_at': '2026-10-20T09:00:00Z'},
      ]);

  @override
  Future<Json> order(String orderId) async => _order;

  @override
  Future<void> releasePayoutHold(String orderId, String reason, {String? expectedHold}) async =>
      calls.add('release $orderId $reason${expectedHold == null ? '' : ' [$expectedHold]'}');

  @override
  Future<PageOf<Json>> customers(int page, int limit, {String? q, String? status, String? role}) async =>
      _list([{'id': 'u1', 'first_name': 'Ananya', 'last_name': 'Rao', 'username': 'ananya', 'phone': '+919811111111', 'orders_count': 3, 'total_spent': 720, 'status': 'suspended'}]);

  @override
  Future<Json> customer(String userId) async => {
        'user': {'id': userId, 'first_name': 'Ananya', 'last_name': 'Rao', 'username': 'ananya', 'email': 'a@example.com', 'phone': '+919811111111', 'created_at': '2026-03-01T10:00:00Z', 'status': 'active'},
        'stats': {'orders': 3, 'spent': 720, 'refunds': 1, 'refunded_amount': 90},
        'recent_orders': [_order],
        'recent_payments': [{'id': 'pay1', 'order_id': 'ord-0001-3b73b1', 'amount': 240, 'status': 'paid', 'razorpay_payment_id': 'pay_N4xYzAbCdEf', 'created_at': '2026-10-24T10:12:00Z'}],
      };

  @override
  Future<PageOf<Json>> payments(int page, int limit, {String? q, String? status}) async => _list([
        {'id': 'pay1', 'order_id': 'ord-0001-3b73b1', 'customer_name': 'Ananya Rao', 'vendor_name': 'Sharma Xerox', 'amount': 240, 'status': 'paid', 'razorpay_payment_id': 'pay_N4xYzAbCdEfGhIjKlMn', 'created_at': '2026-10-24T10:12:00Z'},
      ]);

  @override
  Future<PageOf<Json>> refunds(int page, int limit, {String? status}) async => _list([
        {'id': 'ref1', 'order_id': 'ord-0002-aa11bb', 'customer_name': 'Ananya Rao', 'amount': 90, 'status': 'failed', 'attempts': 2, 'last_error': 'BAD_REQUEST_ERROR', 'reason': 'AUTO_REFUND_DUPLICATE_PAYMENT', 'created_at': '2026-10-20T09:00:00Z'},
      ]);

  @override
  Future<void> declineRefund(String refundId, String reason) async => calls.add('decline $refundId $reason');

  @override
  Future<PageOf<Json>> payouts(int page, int limit, {String? status, String? payoutStatus}) async => _list([
        {
          'id': 'st1',
          'vendor_id': 'v1',
          'business_legal_name': 'Sharma Xerox',
          'amount': 868.79,
          'status': 'pending',
          'payout_status': 'manual_required',
          'period_start': '2026-10-13T00:00:00Z',
          'period_end': '2026-10-19T00:00:00Z',
          'gross_amount': 1000,
          'order_count': 4,
          'gateway_fee': 23.6,
          'commission': 48.82,
          'commission_gst': 8.79,
          'bank_last4': '4321',
        },
      ]);

  @override
  Future<PageOf<Json>> audit(int page, int limit, {String? targetType}) async => _list([
        {'id': 'a1', 'action': 'vendor.approve', 'target_type': 'vendor', 'target_id': 'v1-abcdef', 'admin_username': 'meera', 'created_at': '2026-10-24T10:12:00Z'},
        {'id': 'a2', 'action': 'order.refund', 'target_type': 'order', 'target_id': 'ord-0002-aa11bb', 'reason': 'Shop closed', 'created_at': '2026-10-24T10:12:00Z'},
      ]);

  @override
  Future<Json> health() async => {
        'status': 'ok',
        'timestamp': '2026-10-24T10:12:00Z',
        'database': {'ok': true, 'latency_ms': 3},
        'redis': {'ok': false, 'latency_ms': null},
        'workers': {'expiry': {'ok': true, 'last_seen': '2026-10-24T10:11:00Z'}},
      };

  @override
  Future<Json> counters() async => {'orders': 1200, 'refunds_pending': 2, 'queues': [{'name': 'refunds', 'pending': 0, 'dead_letters': 1}]};

  @override
  Future<PageOf<Json>> ticketsIn(List<String> statuses, int page, int limit) async => _list([
        {'id': 't1', 'subject': 'Print was blurry', 'category': 'print_quality', 'priority': 'high', 'status': 'open', 'order_id': 'ord-0001-3b73b1', 'created_at': '2026-10-24T10:12:00Z'},
      ]);

  @override
  Future<Json> ticket(String ticketId) async => {
        'id': ticketId,
        'subject': 'Print was blurry',
        'category': 'print_quality',
        'priority': 'high',
        'status': 'open',
        'customer_name': 'Ananya Rao',
        'order_id': 'ord-0001-3b73b1',
        'created_at': '2026-10-24T10:12:00Z',
        'messages': [
          {'id': 'm1', 'sender_type': 'user', 'message_type': 'text', 'message': 'The pages are blurry.', 'created_at': '2026-10-24T10:12:00Z'},
          {'id': 'm2', 'sender_type': 'admin', 'message_type': 'status_change', 'message': '[status:in_progress] Looking into it', 'created_at': '2026-10-24T10:20:00Z'},
          {'id': 'm3', 'sender_type': 'admin', 'message_type': 'text', 'message': 'We asked the shop to reprint.', 'created_at': '2026-10-24T10:30:00Z'},
        ],
      };

  @override
  Future<Json> fees() async => {
        'gst_percent': 18,
        'gateway_fee_percent': 2,
        'gateway_fee_with_gst_percent': 2.36,
        'cycles': [
          for (final (days, label, rate) in [(1, 'Daily', 8), (7, 'Weekly', 5), (15, 'Every 15 days', 4), (30, 'Monthly', 3)])
            {'days': days, 'label': label, 'commission_percent': rate, 'commission_with_gst_percent': rate * 1.18, 'example': {'total': 100, 'vendor_earning': 90}},
        ],
        'settings': {'gst_percent': 18, 'gateway_fee_percent': 2, 'commission_percent': {'1': 8, '7': 5, '15': 4, '30': 3}},
      };

  @override
  Future<CouponPage> coupons(int page, int limit, {String? owner}) async => CouponPage(
        _list([
          {'id': 'c1', 'code': 'SAVE20', 'funded_by': 'platform', 'status': 'active', 'is_active': true, 'listed': true, 'summary': '20% off, up to ₹50', 'uses': 3, 'usage_limit': 100, 'discount_total': 120},
        ]),
        {'orders_30d': 12, 'platform_discount_30d': 240, 'shop_discount_30d': 120000},
      );

}

Future<_FakeAdminApi> _pumpAdmin(WidgetTester tester, String location) async {
  final api = _FakeAdminApi();
  final router = GoRouter(initialLocation: location, routes: [
    GoRoute(path: '/overview', builder: (_, _) => const AdminOverviewScreen()),
    GoRoute(path: '/shops', builder: (_, _) => const AdminShopsScreen()),
    GoRoute(path: '/all-orders', builder: (_, _) => const AdminOrdersScreen()),
    GoRoute(path: '/money', builder: (_, _) => const AdminMoneyScreen()),
    GoRoute(path: '/more', builder: (_, _) => const AdminMoreScreen(), routes: [
      GoRoute(path: 'audit', builder: (_, _) => const AdminAuditScreen()),
      GoRoute(path: 'coupons', builder: (_, _) => const AdminCouponsScreen()),
      GoRoute(path: 'customers', builder: (_, _) => const AdminCustomersScreen()),
      GoRoute(path: 'fees', builder: (_, _) => const AdminFeesScreen()),
      GoRoute(path: 'system', builder: (_, _) => const AdminSystemScreen()),
      GoRoute(path: 'tickets', builder: (_, _) => const AdminTicketsScreen()),
    ]),
    GoRoute(path: '/admin-order/:id', builder: (_, s) => AdminOrderScreen(orderId: s.pathParameters['id']!)),
    GoRoute(path: '/admin-shop/:id', builder: (_, s) => AdminShopScreen(vendorId: s.pathParameters['id']!)),
    GoRoute(path: '/admin-customer/:id', builder: (_, s) => AdminCustomerScreen(userId: s.pathParameters['id']!)),
    GoRoute(path: '/admin-ticket/:id', builder: (_, s) => AdminTicketScreen(ticketId: s.pathParameters['id']!)),
  ]);
  addTearDown(router.dispose);
  await tester.binding.setSurfaceSize(const Size(412, 915));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [sessionProvider.overrideWith(_AdminSession.new), adminApiProvider.overrideWithValue(api)],
    child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
  ));
  await _frames(tester);
  return api;
}

Future<void> _frames(WidgetTester tester, [int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void _screenTests() {
  group('admin screens render (fake API)', () {
    final expectations = {
      '/overview': ['GMV today', '₹1,680.00', 'Needs attention', 'Orders kept out of payouts', 'Active shops', 'Top shops, 30 days'],
      '/shops': ['2 shops to review', 'Sharma Xerox', 'Pending review', '2 shops'],
      '/all-orders': ['7 orders today', 'Ananya Rao', '#3B73B1', 'Refund failed · 20 Oct, ${clock24(DateTime.parse('2026-10-20T09:00:00Z').toLocal())}'],
      '/money': ['3 items to handle', 'Payments', 'Ananya Rao', '₹240.00'],
      '/more': ['Admin tools', 'Meera Iyer', '3 open', 'PrintBot $appVersion · Admin'],
      '/more/audit': ['Audit log', 'Approved shop', 'Refunded order'],
      '/more/coupons': ['Coupons', 'SAVE20', 'PrintBot paid', '₹1.20L'],
      '/more/customers': ['340 customers on PrintBot.', 'Ananya Rao', 'Suspended', '1 account'],
      '/more/fees': ['Shop fees', 'Commission by payout cycle', 'Every 15 days'],
      '/more/system': ['1 check needs attention', 'Database', 'Down', '1 dead letters', 'Counters'],
      '/more/tickets': ['Support tickets', 'Print was blurry', 'Print quality · #3B73B1 · high priority'],
      '/admin-order/ord-0001-3b73b1': ['Kept out of payouts', 'Let into payouts', 'PrintBot coupon SAVE20', 'Shop earning', 'Refund order'],
      '/admin-shop/v1': ['Last 30 days', '₹1.60L', '18 min', '••••4321', 'Suspend shop'],
      '/admin-customer/u1': ['Ananya Rao', 'Recent payments', 'All orders from this customer', 'Suspend account'],
      '/admin-ticket/t1': ['Print was blurry', 'Conversation', 'We asked the shop to reprint.', 'High priority'],
    };
    for (final entry in expectations.entries) {
      testWidgets(entry.key, (tester) async {
        await _pumpAdmin(tester, entry.key);
        expect(tester.takeException(), isNull);
        for (final text in entry.value) {
          expect(find.textContaining(text, findRichText: true), findsWidgets, reason: '"$text" on ${entry.key}');
        }
        await _finish(tester);
      });
    }
  });

  group('reason sheets', () {
    testWidgets('declining a refund needs a reason, then sends it', (tester) async {
      final api = await _pumpAdmin(tester, '/money');
      await tester.tap(find.text('Refunds').first);
      await _frames(tester);
      await tester.tap(find.text('Ananya Rao').first);
      await _frames(tester);
      expect(find.text('Duplicate payment'), findsNothing, reason: 'the last error wins over the reason');
      expect(find.text('Last error: BAD_REQUEST_ERROR'), findsOneWidget);
      await tester.tap(find.text('Decline refund…'));
      await _frames(tester);
      await tester.tap(find.widgetWithText(PbButton, 'Decline refund'));
      await _frames(tester);
      expect(find.text('Add a reason of at least 3 characters.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Paid back by UPI');
      await tester.tap(find.widgetWithText(PbButton, 'Decline refund'));
      await _frames(tester, 12);
      expect(api.calls, ['decline ref1 Paid back by UPI']);
      expect(find.text('Add a reason of at least 3 characters.'), findsNothing);
      await _finish(tester);
    });

    testWidgets('lifting a payout hold sends the reason and the hold the admin saw', (tester) async {
      final api = await _pumpAdmin(tester, '/admin-order/ord-0001-3b73b1');
      await tester.tap(find.text('Let into payouts').first);
      await _frames(tester);
      expect(find.textContaining('The shop is paid for this order in its next payout.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Dispute won');
      await tester.tap(find.widgetWithText(PbButton, 'Let into payouts'));
      await _frames(tester, 12);
      // The hold as shown, so the server refuses if a new dispute replaced it meanwhile.
      expect(api.calls, ['release ord-0001-3b73b1 Dispute won [Payment dispute open]']);
      await _finish(tester);
    });


    testWidgets('marking a payout as paid needs the bank reference', (tester) async {
      final api = await _pumpAdmin(tester, '/money');
      await tester.tap(find.text('Payouts').first);
      await _frames(tester);
      await tester.tap(find.text('Sharma Xerox').first);
      await _frames(tester);
      expect(find.textContaining('Sales: ₹1,000.00'), findsOneWidget);
      await tester.tap(find.text('Mark as paid…'));
      await _frames(tester);
      await tester.enterText(find.byType(TextField).first, 'UT');
      await tester.tap(find.widgetWithText(PbButton, 'Mark ₹868.79 as paid'));
      await _frames(tester);
      expect(find.text('Enter the bank or UTR reference (4–64 characters).'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'HDFCN52026102412345');
      await tester.tap(find.widgetWithText(PbButton, 'Mark ₹868.79 as paid'));
      await _frames(tester, 12);
      expect(api.calls, contains('paid st1 HDFCN52026102412345'));
      expect(find.text('Payout marked as paid'), findsOneWidget);
      await _finish(tester);
    });
  });

  group('admin interactions', () {
    testWidgets('swipe left on a shop in review to approve it', (tester) async {
      final api = await _pumpAdmin(tester, '/shops');
      await tester.drag(find.text('Sharma Xerox').first, const Offset(-300, 0));
      await _frames(tester);
      await tester.tap(find.text('Approve'));
      await _frames(tester);
      expect(api.calls, contains('approve v1'));
      expect(find.text('Sharma Xerox approved'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a "Needs attention" line opens the filtered tab', (tester) async {
      final api = await _pumpAdmin(tester, '/overview');
      await tester.tap(find.text('Shops awaiting review'));
      await _frames(tester);
      expect(api.calls, contains('shops pending'));
      expect(find.text('No shops are waiting for review.'), findsNothing);
      await _finish(tester);
    });

    testWidgets('the past-deadline chip filters the orders', (tester) async {
      await _pumpAdmin(tester, '/all-orders');
      expect(find.text('Late order'), findsNothing);
      await tester.tap(find.text('Past deadline'));
      await _frames(tester);
      expect(find.text('Late order'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await _frames(tester);
      expect(find.text('Late order'), findsNothing);
      await _finish(tester);
    });

    testWidgets('a new coupon checks the code, then is created', (tester) async {
      final api = await _pumpAdmin(tester, '/more/coupons');
      await tester.tap(find.text('New PrintBot coupon'));
      await _frames(tester);
      await tester.tap(find.widgetWithText(PbButton, 'Create coupon'));
      await _frames(tester);
      expect(find.text('Use 4 to 20 letters and digits.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(0), 'fest 15');
      await tester.enterText(find.byType(TextField).at(1), '15');
      await tester.tap(find.widgetWithText(PbButton, 'Create coupon'));
      await _frames(tester, 12);
      expect(api.calls, contains('create FEST15 percent 15'));
      expect(find.text('FEST15 created'), findsOneWidget);
      await _finish(tester);
    });
  });
}
