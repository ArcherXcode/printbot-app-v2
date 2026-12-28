import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/push/push_payload.dart' show opensSecureDevices;
import 'package:printbot/core/push/push_refresh.dart' show refreshForPush;
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/data/badges.dart';
import 'package:printbot/features/orders/orders_data.dart' show FollowsOrder;
import 'package:printbot/screens/customer/success.dart';
import 'package:printbot/data/status.dart';
import 'package:printbot/ui/domain.dart' show orderStatusIcon;
import 'package:printbot/screens/customer/notifications.dart';
import 'package:printbot/screens/customer/order_detail.dart';
import 'package:printbot/screens/customer/orders.dart';
import 'package:printbot/screens/customer/orders/order_format.dart';
import 'package:printbot/screens/customer/payment_detail.dart';
import 'package:printbot/screens/customer/payments.dart';
import 'package:printbot/screens/customer/support.dart';
import 'package:printbot/screens/customer/support/tickets.dart';
import 'package:printbot/screens/customer/support_create.dart';
import 'package:printbot/screens/customer/support_ticket.dart';
import 'package:printbot/ui/containers.dart' show TileTone;
import 'package:printbot/ui/feedback.dart' show ToastHost;
import 'package:shared_preferences/shared_preferences.dart';

PageOf<Json> page(int count, {int total = 0, int number = 1}) =>
    PageOf(items: [for (var i = 0; i < count; i++) <String, dynamic>{'id': '$number-$i'}], page: number, limit: 20, total: total);

void main() {
  screenTests();
  storeChecks();

  group('formats (expoPrintbotApp lib/format.ts)', () {
    test('dates and times', () {
      final at = DateTime(2026, 10, 24, 15, 42);
      expect(formatDateTimeOf(at), '24 Oct, 3:42\u202Fpm');
      expect(formatDateTimeOf(null), isNull);
      expect(formatDateTimeOf('not a date'), isNull);
      expect(formatDate(at), '24 Oct 2026');
    });

    test('relative time rounds like the Expo app and falls back to the date', () {
      final now = DateTime(2026, 10, 24, 12);
      expect(relativeTime(now.subtract(const Duration(seconds: 59)), now: now), 'Just now');
      expect(relativeTime(now.subtract(const Duration(minutes: 5, seconds: 20)), now: now), '5 min ago');
      expect(relativeTime(now.subtract(const Duration(minutes: 150)), now: now), '3 h ago');
      expect(relativeTime(DateTime(2026, 10, 20, 9, 5), now: now), '20 Oct, 9:05\u202Fam');
      expect(relativeTime(null, now: now), '');
    });

    test('ETA, order reference, money, first name', () {
      expect(formatEta(45), 'about 45 min');
      expect(formatEta(0.4), 'about 1 min');
      expect(formatEta(90), 'about 1.5 h');
      expect(formatEta(120), 'about 2 h');
      expect(formatEta(0), isNull);
      expect(formatEta('x'), isNull);
      expect(orderRef('3f2a9c1e-77aa-4b1c-9d6e-0b6e6e6488aa'), '#6488AA');
      expect(orderRef('ab-c'), '#ABC');
      expect(orderRef(null), '#——————');
      expect(formatPrice('12.50'), '₹12.50');
      expect(formatPrice(40), '₹40');
      expect(formatPrice(null), '—');
      expect(firstName('  Asha  Rao '), 'Asha');
    });
  });

  group('order wording (lib/orders/status.ts)', () {
    Json order(String status, [Json extra = const {}]) => {
          'status': status,
          'vendor': {'business_legal_name': 'Sharma Xerox'},
          ...extra,
        };

    test('status sentences with and without an ETA', () {
      expect(statusSentence(order('PAID', {'queue': {'orders_ahead': 2, 'estimated_wait_minutes': 12}})), 'Waiting for Sharma Xerox to accept your order. Usually ready in about 12 min.');
      final waiting = {'closed_when_placed': true, 'shop_opened_at': null, 'vendor': {'business_legal_name': 'Sharma Xerox', 'is_open_now': false, 'opens_at': '9:00 am'}};
      expect(statusSentence(order('PAID', waiting)), 'Sharma Xerox is closed. It opens at 9:00 am and checks your order in its first hour.');
      expect(progressSentence(order('PAID', waiting)), contains('full refund'));
      expect(statusSentence(order('PAID', {...waiting, 'vendor': {'business_legal_name': 'Sharma Xerox', 'is_open_now': false, 'opens_at': null}})), 'Sharma Xerox is closed. It checks your order once it opens again.');
      expect(statusSentence(order('PAID', {...waiting, 'shop_opened_at': '2026-12-29T03:30:00.000Z'})), 'Waiting for Sharma Xerox to accept your order.');
      expect(statusSentence(order('ACCEPTED')), 'Sharma Xerox accepted your order and will start printing soon.');
      expect(statusSentence(order('ACCEPTED', {'queue': {'estimated_wait_minutes': 100}})), 'Sharma Xerox accepted your order — ready in about 1.7 h.');
      expect(statusSentence(order('PRINTING')), 'The shop is printing your order.');
      expect(statusSentence(order('READY')), 'Ready to collect. Show your pickup code at the counter.');
      expect(statusSentence(order('EXPIRED')), "The shop didn't finish in time, so this order was cancelled.");
      expect(statusSentence({'status': 'PAID'}), 'Waiting for The shop to accept your order.');
    });

    test('the hero line adds the queue while waiting', () {
      expect(progressSentence(order('PAID', {'queue': {'orders_ahead': 0}})), "Waiting for Sharma Xerox to accept your order. You're next in the queue.");
      expect(progressSentence(order('ACCEPTED', {'queue': {'orders_ahead': 3}})), 'Sharma Xerox accepted your order and will start printing soon. 3 orders ahead of you.');
      expect(progressSentence(order('PRINTING', {'queue': {'orders_ahead': 3}})), 'The shop is printing your order.');
      expect(progressSentence(order('READY')), isNull);
    });

    test('cancellations', () {
      expect(cancellationSentence(order('REJECTED', {'cancellation_reason': 'Printer broken'})), "The shop couldn't print it: Printer broken");
      expect(cancellationSentence(order('REFUND_PENDING', {'cancelled_by': 'vendor'})), "The shop couldn't print this order.");
      expect(cancellationSentence(order('REFUNDED', {'cancelled_by': 'admin'})), 'PrintBot cancelled this order.');
      expect(cancellationSentence(order('EXPIRED')), "The shop didn't finish in time.");
    });

    test('pickup window and code expiry', () {
      final ready = order('READY', {'pickup_closes_at': DateTime(2026, 11, 1, 15, 42).toIso8601String(), 'otp_expiry': DateTime(2026, 11, 1, 15, 42).toIso8601String()});
      expect(pickupDeadlineLabel(ready), 'Collect by 1 Nov, 3:42\u202Fpm');
      expect(pickupDeadlineLabel(order('PRINTING', {'pickup_closes_at': '2026-11-01T10:12:00Z'})), isNull);
      expect(pickupCodeExpiry(ready), DateTime(2026, 11, 1, 15, 42));
      // Held (its shop is suspended): no expiry until the new window.
      expect(pickupCodeExpiry(order('READY', {'pickup_closes_at': null, 'otp_expiry': '2026-11-01T10:12:00Z'})), isNull);
      expect(pickupCodeExpiry(order('READY', {'otp_expiry': '2026-11-01T10:12:00Z'})), isNotNull);
    });

    test('final statuses, icons and service names', () {
      expect(isFinalOrderStatus('completed'), isTrue);
      expect(isFinalOrderStatus('UNCOLLECTED'), isTrue);
      expect(isFinalOrderStatus('REFUND_PENDING'), isFalse);
      expect(isFinalOrderStatus(null), isFalse);
      expect(orderStatusIcon('PRINTING'), LucideIcons.printer);
      expect(orderStatusIcon('EXPIRED'), LucideIcons.circle_x);
      expect(serviceLabel('PASSPORT_PHOTOS'), 'Photos');
      expect(serviceLabel('NEW_THING'), 'New thing');
      expect(serviceLabel(null), 'Print order');
      expect(joinAddress([' 12 MG Road', null, '', 'Bengaluru']), '12 MG Road, Bengaluru');
    });

    test('item settings in plain words', () {
      expect(
        describeItemSettings({'page_size': 'A4', 'color': 'color', 'page_selection': '1-3,5', 'sides': 'double', 'binding_type': 'spiral_binding', 'paper_type': 'bond_paper', 'copies': 2}, 12, true),
        ['A4', 'Colour', 'Pages 1–3, 5 · 4 of 12 pages', 'Both sides', 'Spiral Binding', 'Bond Paper', '2 copies'],
      );
      expect(describeItemSettings({'page_size': 'A3', 'color': 'bw', 'binding_type': 'none', 'paper_type': 'normal_paper'}, 1, true), ['A3', 'Black & white', '1 page', '1 copy']);
      expect(describeItemSettings({'photo_size': 'passport', 'photo_finish': 'glossy', 'copies': 1}, null, false), ['Passport', 'Glossy', '1 copy']);
      expect(describeItemSettings({'cover_color': 'navy_blue', 'golden_border': true, 'color': 'bw'}, null, false), ['Black & white', 'Navy Blue cover + golden border', '1 copy']);
      expect(describeItemSettings(null, 3, true), isEmpty);
      expect(describePageSelection('all', 12), 'All 12 pages');
      expect(describePageSelection('2-20', 12), 'Check the pages');
      expect(describePageSelection('1-2', null), 'Pages 1–2');
    });

    test('payment, refund and ticket badges', () {
      expect(paymentBadge('captured'), (label: 'Paid', tone: StatusTone.success));
      expect(paymentBadge('PENDING'), (label: 'Awaiting payment', tone: StatusTone.neutral));
      expect(refundBadge('processed'), (label: 'Refunded', tone: StatusTone.success));
      expect(refundBadge('on_hold'), (label: 'On hold', tone: StatusTone.neutral));
      expect(ticketBadge('waiting_user').label, 'Waiting for customer');
      expect(ticketBadge(null).label, 'Unknown');
    });
  });

  group('the Orders tab', () {
    test('newest first puts ready orders on top and keeps the rest in order', () {
      final items = <Json>[
        {'id': 'a', 'status': 'PAID'},
        {'id': 'b', 'status': 'READY'},
        {'id': 'c', 'status': 'PRINTING'},
        {'id': 'd', 'status': 'READY'},
      ];
      expect(sortActiveOrders(items, 'newest').map((o) => o['id']), ['b', 'd', 'a', 'c']);
      expect(sortActiveOrders(items, 'oldest').map((o) => o['id']), ['a', 'b', 'c', 'd']);
    });

    test('the header headline', () {
      expect(ordersHeadline(loaded: false), (greeting: null, headline: 'Your orders', subline: null));
      expect(ordersHeadline(loaded: true, inProgress: 3, ready: 1), (greeting: 'Your orders', headline: '1 order ready to collect', subline: '2 more in progress.'));
      expect(ordersHeadline(loaded: true, inProgress: 2, ready: 2).subline, 'Show your pickup code at the counter.');
      expect(ordersHeadline(loaded: true, inProgress: 2).headline, '2 orders in progress');
      expect(ordersHeadline(loaded: true), (greeting: 'Your orders', headline: 'Nothing in progress', subline: null));
    });

    test('paging stops at a short page or when everything is loaded', () {
      expect(hasMorePages([page(20, total: 45)], 20), isTrue);
      expect(hasMorePages([page(20, total: 40), page(20, total: 40, number: 2)], 20), isFalse);
      expect(hasMorePages([page(12, total: 45)], 20), isFalse);
      // Older servers send no total.
      expect(hasMorePages([page(20)], 20), isTrue);
      expect(hasMorePages([page(20)], 20, knownTotal: false), isFalse);
      expect(hasMorePages([], 20), isFalse);
    });

    test('a card says what to do with a ready or closed order', () {
      expect(orderCardTime({'status': 'READY'}), (time: 'Pickup code ready', ready: true, uncollected: false));
      expect(orderCardTime({'status': 'UNCOLLECTED'}).time, 'Pickup window closed');
      expect(orderCardTime({'status': 'PAID', 'created_at': DateTime(2026, 10, 24, 15, 42).toIso8601String()}).time, '24 Oct, 3:42\u202Fpm');
    });
  });

  group('notifications', () {
    test('kinds fall back by prefix', () {
      expect(notificationKind('order.ready').title, 'Ready for pickup');
      expect(notificationKind('ORDER.something').icon, LucideIcons.package);
      expect(notificationKind('refund.weird').tone, TileTone.warning);
      expect(notificationKind('x').icon, LucideIcons.bell);
      expect(notificationKind('app.update').title, 'Update available');
      expect(notificationKind('security.sign_in').title, 'New sign-in');
      expect(opensSecureDevices('security.device_added'), isTrue);
      expect(isStockAlert('inventory.low_stock'), isTrue);
      expect(isSupportUpdate('support.status'), isTrue);
    });

    test('grouped by day, newest first inside each group', () {
      final now = DateTime(2026, 10, 24, 9);
      final groups = groupNotificationsByDay([
        {'id': '1', 'created_at': DateTime(2026, 10, 24, 8).toIso8601String()},
        {'id': '2', 'created_at': DateTime(2026, 10, 23, 22).toIso8601String()},
        {'id': '3', 'created_at': DateTime(2026, 10, 24, 0, 1).toIso8601String()},
        {'id': '4', 'created_at': DateTime(2026, 10, 20).toIso8601String()},
        {'id': '5'},
      ], now: now);
      expect(groups.map((g) => g.title), ['Today', 'Yesterday', 'Earlier']);
      expect(groups[0].items.map((n) => n['id']), ['1', '3']);
      expect(groups[1].items.map((n) => n['id']), ['2']);
      expect(groups[2].items.map((n) => n['id']), ['4', '5']);
    });
  });

  group('payments', () {
    test('tiles show the refund first, then the payment', () {
      expect(paymentTile('paid', 'pending'), (icon: LucideIcons.rotate_ccw, tone: TileTone.warning));
      expect(paymentTile('failed', null), (icon: LucideIcons.circle_x, tone: TileTone.danger));
      expect(paymentTile('created', null).icon, LucideIcons.clock);
      expect(paymentTile('captured', null), (icon: LucideIcons.credit_card, tone: TileTone.brand));
    });

    test('a payment pushed onto the next page shows once', () {
      final rows = uniquePayments([
        {'id': 'p1'},
        {'id': 'p2'},
        {'id': 'p2'},
        {'payment_id': 'p3'},
      ]);
      expect(rows.length, 3);
    });
  });

  group('support (lib/support/tickets.ts)', () {
    const customer = (userId: 'u1', role: Role.user);
    const shop = (userId: 's1', role: Role.vendor);

    test('own tickets and who has to reply', () {
      final mine = {'user_id': 's1', 'status': 'waiting_user'};
      final fromCustomer = {'user_id': 'u9', 'status': 'open'};
      expect(isOwnTicket(fromCustomer, customer), isTrue);
      expect(isOwnTicket(fromCustomer, shop), isFalse);
      expect(needsMyReply(mine, shop), isTrue);
      expect(needsMyReply(fromCustomer, shop), isTrue);
      expect(needsMyReply({'user_id': 'u9', 'status': 'waiting_user'}, shop), isFalse);
    });

    test('status words depend on who is looking', () {
      expect(ticketStatusFor('waiting_user', true), (label: 'Waiting for you', tone: StatusTone.warning));
      expect(ticketStatusFor('waiting_user', false).label, 'Waiting for the customer');
      expect(ticketStatusFor('open', false), (label: 'Needs your reply', tone: StatusTone.warning));
      expect(ticketStatusFor('reopened', true), (label: 'Open again', tone: StatusTone.accent));
      expect(ticketStatusFor('resolved', true).label, 'Resolved');
    });

    test('status changes kept as messages', () {
      expect(statusChangeOf('[status:resolved] Refund sent'), (status: 'resolved', note: 'Refund sent'));
      expect(statusChangeOf('Hello'), isNull);
      expect(statusChangeSentence('PrintBot support', 'resolved'), 'PrintBot support marked this as resolved');
      expect(statusChangeSentence('You', 'odd'), 'You changed the status');
      expect(lastMessageLine({'last_message': '[status:closed]'}), 'Status: closed');
      expect(lastMessageLine({'last_message': 'Thanks!'}), 'Thanks!');
      expect(lastMessageLine({}), isNull);
    });

    test('who wrote a message', () {
      final ticket = {'vendor_name': 'Sharma Xerox', 'customer_name': ' Asha '};
      expect(senderOf({'sender_id': 'u1', 'sender_type': 'user'}, ticket, customer), (name: 'You', mine: true));
      expect(senderOf({'sender_type': 'user'}, ticket, customer), (name: 'You', mine: true));
      expect(senderOf({'sender_type': 'admin', 'sender_id': 'a1'}, ticket, customer), (name: 'PrintBot support', mine: false));
      expect(senderOf({'sender_type': 'vendor', 'sender_id': 's1'}, ticket, customer), (name: 'Sharma Xerox', mine: false));
      expect(senderOf({'sender_type': 'user', 'sender_id': 'u9'}, ticket, shop), (name: 'Asha', mine: false));
    });

    test('a new conversation: priority, subject and what it is about', () {
      final payment = customerTopics.firstWhere((t) => t.category == 'payment_failed');
      expect(ticketPayload(topic: payment, problem: 'duplicate_debit', message: '  Charged twice for one order  ', paymentId: 'pay_1'), {
        'category': 'payment_failed',
        'subcategory': 'duplicate_debit',
        'priority': 'high',
        'subject': 'Charged twice',
        'message': 'Charged twice for one order',
        'payment_id': 'pay_1',
      });
      final quality = customerTopics.first;
      final withOrder = ticketPayload(topic: quality, problem: 'color_issue', message: 'Colours look faded on every page', orderId: 'abc-def-123456', paymentId: 'pay_1');
      expect(withOrder['subject'], 'Colours faded or wrong — order #123456');
      expect(withOrder['priority'], 'medium');
      expect(withOrder['order_id'], 'abc-def-123456');
      expect(withOrder.containsKey('payment_id'), isFalse);
      expect(orderLinkedCategories.contains(quality.category), isTrue);
      expect(ticketCategoryIcon('refund'), LucideIcons.rotate_ccw);
      expect(ticketCategoryIcon('billing'), LucideIcons.message_circle);
    });
  });
}

// ---------------------------------------------------------------------------------------------------------------
// The screens, rendered against an API faked at the HTTP layer (nothing leaves the test).
// ---------------------------------------------------------------------------------------------------------------

class _FakeHttp implements HttpClientAdapter {
  _FakeHttp(this.routes);
  final Map<String, Object> Function(RequestOptions options) routes;
  final requests = <RequestOptions>[];

  static String jwt(Map<String, Object> claims) => 'x.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.y';

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final key = '${options.method} ${options.path}';
    if (key == 'POST /auth/login') {
      final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      return ResponseBody.fromString(jsonEncode({'success': true, 'data': {'access_token': jwt({'sub': 'u1', 'role': 'USER', 'exp': exp})}}), 200,
          headers: {'content-type': ['application/json'], 'set-cookie': ['refresh_token=r1; Path=/v1/api/auth; HttpOnly']});
    }
    final data = routes(options)[key];
    if (data == null) return ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404);
    return ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

final _now = DateTime.now();
String _ago(Duration d) => _now.subtract(d).toIso8601String();

final Json _readyOrder = {
  'id': 'aaaa-bbbb-6e6488',
  'status': 'READY',
  'total_price': '120.00',
  'subtotal': 150,
  'discount': 30,
  'coupon': {'code': 'WELCOME50', 'funded_by': 'platform', 'discount': 30},
  'gst_included': 18.3,
  'created_at': _ago(const Duration(hours: 2)),
  'accepted_at': _ago(const Duration(hours: 1, minutes: 50)),
  'printing_at': _ago(const Duration(hours: 1, minutes: 40)),
  'ready_at': _ago(const Duration(hours: 1)),
  'pickup_closes_at': _now.add(const Duration(hours: 20)).toIso8601String(),
  'otp_expiry': _now.add(const Duration(hours: 20)).toIso8601String(),
  'pickup_otp': '482913',
  'service_type': 'NORMAL_PRINT',
  'vendor': {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'address_line_1': '12 MG Road', 'city': 'Bengaluru', 'phone_contact': '+91 99999 00000', 'latitude': 12.97, 'longitude': 77.59},
  'items': [
    {'id': 'i1', 'type': 'document', 'original_name': 'Thesis.pdf', 'page_count': 12, 'settings': {'page_size': 'A4', 'color': 'bw', 'page_selection': 'all', 'copies': 2, 'notes': 'Staple please'}},
    {'id': 'i2', 'type': 'document', 'sealed': true, 'file_id': 'f1', 'sealed_kind': 'text', 'page_count': 2, 'settings': {'page_size': 'A4', 'color': 'bw'}},
  ],
  'stationery_items': [
    {'id': 's1', 'name': 'Blue pen', 'quantity': 2, 'line_total': '20'},
  ],
  'payment': {'status': 'paid', 'amount': 120},
  'queue': {'orders_ahead': 0, 'estimated_wait_minutes': null},
  'invoices': [],
};

final Json _collectedOrder = {
  ..._readyOrder,
  'id': 'cccc-dddd-111111',
  'status': 'COMPLETED',
  'completed_at': _ago(const Duration(minutes: 30)),
  'can_review': true,
  'invoices': [
    {'id': 'inv1', 'kind': 'sale', 'number': 'INV/26-27/000011', 'issued_at': _ago(const Duration(minutes: 30)), 'total': 150},
  ],
};

final Json _cancelledOrder = {
  ..._readyOrder,
  'id': 'eeee-ffff-222222',
  'status': 'REFUND_PENDING',
  'cancelled_by': 'vendor',
  'cancellation_reason': 'Printer broken',
  'refund': {'status': 'pending', 'amount': 120},
};

Map<String, Object> _routes(RequestOptions options) {
  final status = '${options.queryParameters['status'] ?? ''}';
  return {
    'GET /users/me': {'id': 'u1', 'first_name': 'Ananya', 'last_name': 'Rao', 'email': 'ananya@example.com'},
    'GET /orders/history': {
      'items': status.contains('PAID')
          ? [
              {'id': 'o-paid-000001', 'status': 'PAID', 'total_price': 40, 'service_type': 'NORMAL_PRINT', 'vendor_name': 'Sharma Xerox', 'item_count': 2, 'created_at': _ago(const Duration(minutes: 10))},
              {'id': _readyOrder['id'], 'status': 'READY', 'total_price': 120, 'service_type': 'PASSPORT_PHOTOS', 'vendor_name': 'Photo Point', 'item_count': 1, 'created_at': _ago(const Duration(hours: 2))},
            ]
          : [
              if (status.contains('REFUNDED'))
                {'id': _cancelledOrder['id'], 'status': 'REFUND_PENDING', 'total_price': 45, 'service_type': 'NORMAL_PRINT', 'vendor_name': 'Quick Copy', 'item_count': 1, 'created_at': _ago(const Duration(days: 1))},
              if (status.contains('COMPLETED')) ...[
              {'id': _collectedOrder['id'], 'status': 'COMPLETED', 'total_price': 150, 'service_type': 'HARD_BINDING', 'vendor_name': 'Bind It', 'item_count': 1, 'created_at': _ago(const Duration(days: 3))},
              {'id': 'o-unc-000003', 'status': 'UNCOLLECTED', 'total_price': 10, 'service_type': 'NORMAL_PRINT', 'vendor_name': 'Sharma Xerox', 'item_count': 1, 'created_at': _ago(const Duration(days: 9))},
              ],
            ],
      'page': 1,
      'limit': 20,
      'total': 2,
    },
    'GET /orders/${_readyOrder['id']}': _readyOrder,
    'GET /orders/${_collectedOrder['id']}': _collectedOrder,
    'GET /orders/${_cancelledOrder['id']}': _cancelledOrder,
    'GET /sealed-files/f1': {'file_id': 'f1', 'kind': 'text', 'can_edit': true, 'edited_by': 'shop', 'edited_at': _ago(const Duration(hours: 1)), 'paid_pages': 2},
    'POST /orders/${_readyOrder['id']}/regenerate-otp': {'pickup_otp': '111222'},
    'GET /notifications/history': {
      'items': [
        {'id': 'n1', 'type': 'order.ready', 'message': 'Your order at Sharma Xerox is ready.', 'order_id': _readyOrder['id'], 'created_at': _ago(const Duration(minutes: 5))},
        {'id': 'n2', 'type': 'refund.processed', 'title': 'Refund sent', 'message': '₹40 went back to your UPI.', 'read_at': _ago(const Duration(days: 1)), 'created_at': _ago(const Duration(days: 2))},
      ],
      'page': 1,
      'limit': 30,
      'total': 2,
    },
    'PATCH /notifications/n1/read': {'id': 'n1'},
    'PATCH /notifications/read-all': {'read_all': true},
    'DELETE /notifications/n1': {'deleted': true},
    'DELETE /notifications': {'deleted_all': true},
    'GET /support/tickets': {
      'items': [
        {'id': 't1', 'user_id': 'u1', 'status': 'waiting_user', 'category': 'refund', 'subject': "Refund hasn't arrived", 'last_message': 'Could you share the UTR?', 'order_id': _cancelledOrder['id'], 'created_at': _ago(const Duration(days: 1))},
      ],
      'page': 1,
      'limit': 50,
      'total': 1,
    },
    'GET /support/tickets/t1': {
      'id': 't1',
      'user_id': 'u1',
      'status': 'waiting_user',
      'subject': "Refund hasn't arrived",
      'order_id': _cancelledOrder['id'],
      'messages': [
        {'id': 'm1', 'sender_type': 'user', 'sender_id': 'u1', 'message': 'My refund has not come yet.', 'created_at': _ago(const Duration(days: 1))},
        {'id': 'm2', 'sender_type': 'system', 'message': '[status:in_progress]', 'created_at': _ago(const Duration(hours: 20))},
        {'id': 'm3', 'sender_type': 'admin', 'sender_id': 'a1', 'message': 'Could you share the UTR?', 'created_at': _ago(const Duration(hours: 19))},
      ],
    },
    'POST /support/tickets': {'id': 't2', 'status': 'open'},
    'GET /users/payments': {
      'items': [
        {'id': 'p1', 'order_id': _readyOrder['id'], 'vendor_name': 'Sharma Xerox', 'amount': 120, 'status': 'paid', 'created_at': _ago(const Duration(hours: 2))},
        {'id': 'p2', 'order_id': _cancelledOrder['id'], 'vendor_name': 'Sharma Xerox', 'amount': 40, 'status': 'paid', 'refund_status': 'pending', 'created_at': _ago(const Duration(days: 1))},
        {'id': 'p3', 'vendor_name': 'Photo Point', 'amount': 60, 'status': 'failed', 'created_at': _ago(const Duration(days: 4))},
      ],
      'page': 1,
      'limit': 50,
      'total': 3,
    },
  };
}

/// Signs in through the fake API, then shows [path] in a small router with the area's screens.
Future<_FakeHttp> _pumpScreen(WidgetTester tester, String path, {Map<String, Object> Function(RequestOptions options) routes = _routes, Brightness brightness = Brightness.light, Size size = const Size(412, 915), double textScale = 1}) async {
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final http = _FakeHttp(routes);
  final container = ProviderContainer(overrides: [httpAdapterProvider.overrideWithValue(http), preferencesProvider.overrideWithValue(prefs)]);
  addTearDown(container.dispose);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(sessionProvider.notifier).signIn('demo.customer', 'password123');
  });
  // As core/router.dart.
  GoRoute order(String path) => GoRoute(path: path, builder: (_, s) => OrderDetailScreen(orderId: s.pathParameters['id']!, fromPayment: s.uri.queryParameters['from'] == 'payment'));
  GoRoute payment(String path) =>
      GoRoute(path: path, builder: (_, s) => PaymentDetailScreen(id: s.pathParameters['id']!, initial: s.extra as Map<String, dynamic>?, fromOrder: s.uri.queryParameters['from'] == 'order'));
  final router = GoRouter(initialLocation: path, routes: [
    GoRoute(path: '/orders', builder: (_, _) => const OrdersScreen(), routes: [order(':id'), payment('payments/:id')]),
    GoRoute(path: '/success/:id', builder: (_, s) => SuccessScreen(orderId: s.pathParameters['id']!)),
    GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
    GoRoute(path: '/support', builder: (_, _) => const SupportScreen()),
    GoRoute(path: '/support/create', builder: (_, _) => const SupportCreateScreen()),
    GoRoute(path: '/support/ticket/:id', builder: (_, s) => SupportTicketScreen(ticketId: s.pathParameters['id']!)),
    GoRoute(path: '/payments', builder: (_, _) => const PaymentsScreen(), routes: [payment(':id'), order('orders/:id')]),
  ]);
  addTearDown(router.dispose);
  await tester.binding.setSurfaceSize(size);
  if (size != const Size(412, 915)) {
    // Layout reads the window (MediaQuery), not the surface: a tablet test sizes both.
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
  }
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(theme: buildTheme(brightness), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return http;
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void screenTests() {
  group('the order after paying keeps up with the shop', () {
    var status = 'PAID';
    Map<String, Object> routes(RequestOptions options) => {
          ..._routes(options),
          'GET /orders/o-new-000009': {..._readyOrder, 'id': 'o-new-000009', 'status': status}..remove('pickup_otp'),
        };
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    int asked(_FakeHttp http) => http.requests.where((r) => r.path == '/orders/o-new-000009').length;

    for (final path in ['/success/o-new-000009', '/orders/o-new-000009']) {
      testWidgets('$path: a push updates it at once, coming back to the app too, and it asks by itself', (tester) async {
        status = 'PAID';
        final http = await _pumpScreen(tester, path, routes: routes);
        expect(find.textContaining('accepted your order'), findsNothing);

        // The shop accepts: the push arrives while the screen is open.
        status = 'ACCEPTED';
        final container = ProviderScope.containerOf(tester.element(find.byType(ToastHost)), listen: false);
        refreshForPush(container, 'order.accepted', 'o-new-000009');
        await settle(tester);
        expect(find.textContaining('accepted your order'), findsWidgets);

        // Back from another app.
        var before = asked(http);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle(tester);
        expect(asked(http), greaterThan(before));

        // Without notifications: within a few seconds.
        status = 'COMPLETED';
        await tester.pump(FollowsOrder.every);
        await settle(tester);
        before = asked(http);
        await tester.pump(FollowsOrder.every * 3);
        await settle(tester);
        expect(asked(http), before, reason: 'a finished order is not asked for again');
        await _finish(tester);
      });
    }
  });

  group('screens render (fake API)', () {
    testWidgets('Orders: header, segments with counts, in progress (ready first) and past', (tester) async {
      await _pumpScreen(tester, '/orders');
      // The page header: "Orders" and the state as a tag. (What is next under it has no room in the test's wide font:
      // page_header_test.dart.)
      expect(find.text('1 order ready to collect'), findsOneWidget);
      expect(find.text('In progress'), findsWidgets);
      expect(find.text('Earlier'), findsOneWidget);
      expect(find.text('Photo Point'), findsOneWidget);
      expect(find.text('Pickup code ready'), findsOneWidget);
      expect(find.text('Pickup window closed'), findsOneWidget);
      // Ready orders come first under "In progress".
      expect(tester.getTopLeft(find.text('Photo Point')).dy, lessThan(tester.getTopLeft(find.text('Sharma Xerox').first).dy));
      // The sort is an icon beside the search; it says the order to screen readers.
      expect(find.text('Newest'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Sorted newest first. Change'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Sort orders'), findsOneWidget);
      expect(find.text('Price: high to low'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Order ready: ticket, collect-by, progress, items, payment, help', (tester) async {
      await _pumpScreen(tester, '/orders/${_readyOrder['id']}');
      expect(find.text('482913'), findsOneWidget);
      expect(find.text('New code'), findsOneWidget);
      expect(find.textContaining('Collect by'), findsOneWidget);
      expect(find.text('Progress'), findsOneWidget);
      expect(find.text('Sharma Xerox'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Items (3)'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Thesis.pdf'), findsOneWidget);
      expect(find.text('Legal document · end-to-end encrypted'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Offer WELCOME50'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Prices include GST'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Get help with this order'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('#6E6488'), findsWidgets);
      await _finish(tester);
    });

    testWidgets('Order collected: rating card and invoice; cancelled: refund banner', (tester) async {
      await _pumpScreen(tester, '/orders/${_collectedOrder['id']}');
      expect(find.text('Rate Sharma Xerox'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Tax invoice'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('INV/26-27/000011'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Order cancelled: refund in progress', (tester) async {
      await _pumpScreen(tester, '/orders/${_cancelledOrder['id']}', brightness: Brightness.dark);
      expect(find.text('Refund in progress'), findsWidgets);
      expect(find.textContaining("The shop couldn't print it: Printer broken"), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Orders: Cancelled has the rejected and cancelled ones, Past the collected and not collected ones', (tester) async {
      final http = await _pumpScreen(tester, '/orders');
      Future<void> choose(String tab) async {
        await tester.tap(find.textContaining(tab).first);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      expect(find.text('Photo Point'), findsOneWidget);
      expect(find.text('Quick Copy'), findsOneWidget, reason: 'All has everything');
      await choose('Cancelled 2');
      expect(find.text('Quick Copy'), findsOneWidget);
      expect(find.text('Bind It'), findsNothing);
      expect(find.text('Photo Point'), findsNothing);
      await choose('Past 2');
      expect(find.text('Bind It'), findsOneWidget);
      expect(find.text('Quick Copy'), findsNothing);
      await choose('In progress 2');
      expect(find.text('Photo Point'), findsOneWidget);
      expect(find.text('Bind It'), findsNothing);
      final asked = {for (final r in http.requests) if (r.path == '/orders/history') r.queryParameters['status']};
      expect(asked, {'PAID,ACCEPTED,PRINTING,READY', 'REFUND_PENDING,REFUNDED,EXPIRED', 'COMPLETED,UNCOLLECTED', 'COMPLETED,UNCOLLECTED,REFUND_PENDING,REFUNDED,EXPIRED'});
      await _finish(tester);
    });

    testWidgets('Notifications: mark one read, clear one, clear all', (tester) async {
      final http = await _pumpScreen(tester, '/notifications');
      Future<void> wait() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      bool sent(String method, String path) => http.requests.any((r) => r.method == method && r.path == path);
      await tester.tap(find.bySemanticsLabel('More for Ready for pickup'));
      await wait();
      await tester.tap(find.text('Mark as read'));
      await wait();
      expect(sent('PATCH', '/notifications/n1/read'), isTrue);
      await tester.tap(find.bySemanticsLabel('More for Ready for pickup'));
      await wait();
      await tester.tap(find.text('Clear').last);
      await wait();
      expect(sent('DELETE', '/notifications/n1'), isTrue);
      expect(find.text('Ready for pickup'), findsNothing, reason: 'gone at once');
      expect(find.text('Refund sent'), findsOneWidget);

      await tester.tap(find.text('Clear all'));
      await wait();
      expect(find.text('Clear all notifications?'), findsOneWidget);
      expect(sent('DELETE', '/notifications'), isFalse, reason: 'asks first');
      await tester.tap(find.text('Clear all').last);
      await wait();
      expect(sent('DELETE', '/notifications'), isTrue);
      expect(find.text('No notifications yet.'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Notifications: unread summary and day groups', (tester) async {
      await _pumpScreen(tester, '/notifications');
      expect(find.text('1 unread'), findsOneWidget);
      expect(find.text('Mark all read'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Ready for pickup'), findsOneWidget);
      expect(find.text('Refund sent'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Support: get help, conversations, email', (tester) async {
      await _pumpScreen(tester, '/support');
      expect(find.text('Get help'), findsOneWidget);
      expect(find.text('1 conversation waiting for you'), findsOneWidget);
      expect(find.text('Waiting for you'), findsOneWidget);
      expect(find.text(supportEmail), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Support conversation: messages, status line and reply box', (tester) async {
      await _pumpScreen(tester, '/support/ticket/t1');
      expect(find.text('My refund has not come yet.'), findsOneWidget);
      expect(find.textContaining('PrintBot support started working on this'), findsOneWidget);
      expect(find.text('Write a message'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Get help: refuses a short message, sends a good one', (tester) async {
      final http = await _pumpScreen(tester, '/support/create?orderId=${_readyOrder['id']}');
      expect(find.text('About order'), findsOneWidget);
      expect(find.text('Pages cut off or misaligned'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Tell us a little more (at least 15 characters) so we can help quickly.'), findsOneWidget);
      expect(http.requests.where((r) => r.method == 'POST' && r.path == '/support/tickets'), isEmpty);
      await _finish(tester);
    });

    testWidgets('Get help from Help and support: sends, plays the check, goes back with a toast', (tester) async {
      final http = await _pumpScreen(tester, '/support');
      await tester.tap(find.text('Get help'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text("What's it about?"), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'The pages were cut off at the bottom.');
      await tester.pump();
      expect(find.text('37 of at least 15 characters'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pump(const Duration(milliseconds: 200));
      final sent = http.requests.where((r) => r.method == 'POST' && r.path == '/support/tickets').toList();
      expect(sent, hasLength(1));
      expect((sent.single.data as Map)['category'], 'other');
      expect(find.text('We got your message'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1200));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Help and support'), findsWidgets);
      expect(find.text('We will reply as soon as we can.'), findsOneWidget, reason: 'the toast');
      await _finish(tester);
    });

    testWidgets('Payments: filter and rows with refund pills', (tester) async {
      await _pumpScreen(tester, '/payments');
      expect(find.text('Refunded'), findsOneWidget);
      expect(find.text('Refund pending'), findsOneWidget);
      expect(find.text('Failed'), findsWidgets);
      expect(find.text('Photo Point'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('Payments: sorted as Orders are', (tester) async {
      await _pumpScreen(tester, '/payments');
      List<String> amounts() {
        final found = [for (final amount in ['₹120', '₹40', '₹60']) (tester.getTopLeft(find.text(amount)).dy, amount)]..sort((a, b) => a.$1.compareTo(b.$1));
        return [for (final (_, amount) in found) amount];
      }

      expect(amounts(), ['₹120', '₹40', '₹60'], reason: 'newest first');
      var shown = 'newest first';
      for (final (choice, order) in [
        ('Amount: high to low', ['₹120', '₹60', '₹40']),
        ('Amount: low to high', ['₹40', '₹60', '₹120']),
        ('Oldest first', ['₹60', '₹40', '₹120']),
      ]) {
        await tester.tap(find.bySemanticsLabel('Sorted $shown. Change'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.tap(find.text(choice));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(amounts(), order, reason: choice);
        shown = choice.toLowerCase();
      }
      await _finish(tester);
    });

    test('a payment search looks inside the long IDs only for a long piece of one', () {
      final item = <String, dynamic>{'vendor_name': 'Copy Corner', 'amount': 50, 'status': 'paid', 'order_id': '1f108a2b-0000-4000-8000-0000000abcde', 'razorpay_payment_id': 'pay_Nx108Qwerty12'};
      expect(paymentMatches(item, '108'), isFalse);
      expect(paymentMatches(item, 'pay_Nx108Qwerty12'), isTrue);
      expect(paymentMatches(item, '1f108a2b-0000'), isTrue);
      expect(paymentMatches(item, orderRef(item['order_id'])), isTrue);
      expect(paymentMatches(item, 'copy 50 paid'), isTrue);
    });

    testWidgets('Payments: search by shop, amount, order number and status; nothing found; cleared', (tester) async {
      await _pumpScreen(tester, '/payments');
      Future<void> search(String text) async {
        await tester.enterText(find.byType(TextField), text);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      for (final (text, shown, gone) in [('photo point', '₹60', '₹120'), ('₹40', '₹40', '₹60'), (orderRef(_readyOrder['id']), '₹120', '₹40'), ('sharma pending', '₹40', '₹120')]) {
        await search(text);
        // In the list, not what was typed in the search field.
        expect(find.byWidgetPredicate((w) => w is Text && w.data == shown), findsOneWidget, reason: text);
        expect(find.byWidgetPredicate((w) => w is Text && w.data == gone), findsNothing, reason: text);
      }
      await search('zebra');
      expect(find.text('No payments match “zebra”.'), findsOneWidget);
      await search('');
      expect(find.text('₹120'), findsOneWidget);
      expect(find.text('₹60'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a payment opens its own page, its order opens in the same tab, and the links go back and forth', (tester) async {
      await _pumpScreen(tester, '/payments');
      await _go(tester, find.text('₹40').first);
      expect(find.text('Payment details'), findsOneWidget);
      expect(find.text('Refund pending'), findsWidgets);
      expect(_path(tester, PaymentDetailScreen), '/payments/p2');
      await _go(tester, find.text('Order ${orderRef(_cancelledOrder['id'])}'));
      expect(_path(tester, OrderDetailScreen), '/payments/orders/${_cancelledOrder['id']}', reason: 'still the Payments tab');
      // The order's link goes back to the payment it came from, not to a second copy of it.
      await _go(tester, find.text('Payment details').last);
      expect(find.byType(OrderDetailScreen), findsNothing);
      expect(find.byType(PaymentDetailScreen), findsOneWidget);
      await _go(tester, find.bySemanticsLabel('Back').last);
      expect(find.byType(PaymentDetailScreen), findsNothing);
      expect(find.byType(PaymentsScreen), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('an order opens its payment inside the Orders tab', (tester) async {
      await _pumpScreen(tester, '/orders/${_readyOrder['id']}');
      await _go(tester, find.text('Payment details').last);
      expect(_path(tester, PaymentDetailScreen), '/orders/payments/${_readyOrder['id']}');
      expect(find.text('₹120'), findsWidgets);
      await _go(tester, find.text('Order ${orderRef(_readyOrder['id'])}'));
      expect(find.byType(PaymentDetailScreen), findsNothing);
      expect(find.byType(OrderDetailScreen), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a failed payment has a page without an order; an unknown one says so', (tester) async {
      await _pumpScreen(tester, '/payments/p3');
      expect(find.text("This payment didn't go through"), findsOneWidget);
      expect(find.text('No order was placed for it.'), findsOneWidget);
      await _finish(tester);
      await _pumpScreen(tester, '/payments/nope');
      expect(find.text("Couldn't load this payment."), findsOneWidget);
      await _finish(tester);
    });
  });
}

/// Taps and lets the page change finish.
Future<void> _go(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder);
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

String _path(WidgetTester tester, Type screen) => GoRouterState.of(tester.element(find.byType(screen).last)).uri.path;

/// Store review checks for the customer's order screens (see vendor_test.dart storeChecks): contrast, 48 dp / 44 pt
/// tap targets and labels in light and dark, 200% text, and the tablet list–detail layout.
void storeChecks() {
  group('store checks', () {
    final screens = ['/orders', '/orders/${_readyOrder['id']}', '/notifications', '/support', '/payments', '/payments/p2', '/payments/p3'];
    for (final brightness in Brightness.values) {
      for (final path in screens) {
        testWidgets('$path in ${brightness.name}: contrast, tap targets, labels', (tester) async {
          final semantics = tester.ensureSemantics();
          await _pumpScreen(tester, path, brightness: brightness);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          semantics.dispose();
          await _finish(tester);
        });
      }
    }
    for (final path in screens) {
      testWidgets('$path at 200% text: nothing overflows', (tester) async {
        await _pumpScreen(tester, path, textScale: 2);
        expect(tester.takeException(), isNull);
        await _finish(tester);
      });
    }
    testWidgets('tablet: orders and the open order side by side', (tester) async {
      await _pumpScreen(tester, '/orders', size: const Size(1280, 800));
      expect(find.text('Choose an order'), findsOneWidget);
      await tester.tap(find.text('Photo Point'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('482913'), findsOneWidget, reason: 'the order opens in the right pane');
      expect(find.byType(OrdersScreen), findsOneWidget);
      await _finish(tester);
    });
  });
}
