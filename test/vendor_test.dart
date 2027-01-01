import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:printbot/core/api/api_client.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/token_store.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/print/printer.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/vendor/board.dart';
import 'package:printbot/screens/vendor/data/vendor_api.dart';
import 'package:printbot/screens/vendor/earnings.dart';
import 'package:printbot/screens/vendor/labels/label.dart';
import 'package:printbot/screens/vendor/labels/label_printing.dart';
import 'package:printbot/screens/vendor/labels/pickup_labels.dart';
import 'package:printbot/screens/vendor/offers.dart';
import 'package:printbot/screens/vendor/prices.dart';
import 'package:printbot/screens/vendor/stationery.dart';
import 'package:printbot/screens/vendor/order_file.dart' show checkBeforeAcceptNote;
import 'package:printbot/screens/vendor/vendor_order.dart';
import 'package:printbot/ui/ui.dart';
import 'package:printbot/screens/vendor/logic/board_logic.dart';
import 'package:printbot/features/coupons/coupons.dart';
import 'package:printbot/data/models.dart' show cleanCouponCode;
import 'package:printbot/features/fees/fees.dart';
import 'package:printbot/features/orders/notifications_bell.dart';
import 'package:printbot/screens/vendor/logic/pricing.dart';
import 'package:printbot/screens/vendor/logic/stationery.dart';
import 'package:printbot/screens/vendor/logic/vendor_format.dart';

import 'support/design_fakes.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    _preferences = await SharedPreferences.getInstance();
  });

  group('board', () {
    test('one next action per status, reject only before printing', () {
      expect(nextAction('PAID')!.action, VendorAction.accept);
      expect(nextAction('paid')!.short, 'Accept');
      expect(nextAction('ACCEPTED')!.label, 'Start printing');
      expect(nextAction('PRINTING')!.label, 'Mark as ready');
      expect(nextAction('READY')!.short, 'Verify');
      expect(nextAction('COMPLETED'), isNull);
      expect(canReject('PAID'), isTrue);
      expect(canReject('ACCEPTED'), isTrue);
      expect(canReject('PRINTING'), isFalse);
      expect(canReject('READY'), isFalse);
    });

    test('groups open orders by column, closest deadline first, and counts them', () {
      final now = DateTime.utc(2026, 12, 19, 10);
      final orders = [
        {'id': 'a', 'status': 'PAID', 'created_at': now.subtract(const Duration(hours: 1)).toIso8601String()},
        {'id': 'b', 'status': 'PAID', 'created_at': now.subtract(const Duration(hours: 20)).toIso8601String()},
        {'id': 'c', 'status': 'PAID', 'expiry_at': now.add(const Duration(hours: 2)).toIso8601String()},
        {'id': 'd', 'status': 'PRINTING', 'created_at': now.toIso8601String()},
        {'id': 'e', 'status': 'READY'},
        {'id': 'f', 'status': 'COMPLETED'},
      ];
      final groups = groupByColumn(orders);
      expect(groups['PAID']!.map((o) => o['id']), ['c', 'b', 'a']);
      expect(groups['ACCEPTED'], isEmpty);
      expect(groups['PRINTING']!.length, 1);
      expect(groups['READY']!.length, 1);
      expect(groups.values.expand((list) => list).any((o) => o['id'] == 'f'), isFalse);
    });

    test('only orders the board has not seen are new (none on the first load)', () {
      final paid = [
        {'id': 'a'},
        {'id': 'b'},
      ];
      expect(freshOrders(null, paid), isEmpty);
      expect(freshOrders({'a'}, paid).map((o) => o['id']), ['b']);
      expect(freshOrders({'a', 'b'}, paid), isEmpty);
    });

    test('row wording: files, pages and total; photos counted as photos', () {
      expect(boardRowWhat({'item_count': '2', 'total_pages': 14, 'total_price': '40.00'}), '2 files · 14 pages · ₹40');
      expect(boardRowWhat({'item_count': 1, 'page_count': 1, 'total_price': 12.5}), '1 file · 1 page · ₹12.50');
      expect(boardRowWhat({'service_type': 'PASSPORT_PHOTOS', 'item_count': 0, 'total_pages': 8, 'total_price': 120}), '1 photo · ₹120');
    });

    test('time left turns amber under 6 h, red under 1 h, and stops once ready', () {
      final now = DateTime.utc(2026, 12, 19, 12);
      String created(Duration ago) => now.subtract(ago).toIso8601String();
      final calm = boardRowTime({'status': 'PAID', 'created_at': created(const Duration(hours: 4))}, now);
      expect(calm.text, '20 h left');
      expect(calm.tone, DeadlineTone.neutral);
      final soon = boardRowTime({'status': 'ACCEPTED', 'created_at': created(const Duration(hours: 20, minutes: 30))}, now);
      expect(soon.text, '3 h 30 min left');
      expect(soon.tone, DeadlineTone.warning);
      final late = boardRowTime({'status': 'PRINTING', 'created_at': created(const Duration(hours: 23, minutes: 18))}, now);
      expect(late.text, '42 min left');
      expect(late.tone, DeadlineTone.danger);
      expect(boardRowTime({'status': 'PAID', 'created_at': created(const Duration(hours: 25))}, now).text, 'Past the 24 h deadline');
      expect(boardRowTime({'status': 'READY', 'created_at': created(const Duration(hours: 30))}, now).text, 'Waiting for pickup');
      expect(boardRowTime({'status': 'READY', 'pickup_otp': '048213'}, now).text, 'Code 048 213');
    });
  });

  group('formatting', () {
    test('order refs, durations, names', () {
      expect(orderRef('4f1c2a9e-0b7d-4e3a-9c55-1d2e3b6e6488'), '#6E6488');
      expect(orderRef('ab'), '#AB');
      expect(orderRef(null), '#——————');
      expect(formatDuration(const Duration(minutes: 42)), '42 min');
      expect(formatDuration(const Duration(hours: 5)), '5 h');
      expect(formatDuration(const Duration(hours: 5, minutes: 20)), '5 h 20 min');
      expect(formatDuration(const Duration(minutes: -5)), '0 min');
      expect(firstName('  Asha  Rao '), 'Asha');
      expect(personName('Asha', null), 'Asha');
      expect(personName(null, null, 'Customer'), 'Customer');
      expect(formatPrice('12.00'), '₹12');
      expect(formatPrice(12.5), '₹12.50');
      expect(formatPrice(null), '—');
      expect(toBool('1'), isTrue);
      expect(toBool(0), isFalse);
      expect(toBool('false'), isFalse);
      expect(serviceLabel('HARD_BINDING'), 'Hard binding');
      expect(serviceLabel('SOMETHING_NEW'), 'Something new');
      expect(serviceLabel(null), 'Print order');
    });

    test('item settings in plain words', () {
      expect(
        describeItemSettings({'page_size': 'A4', 'color': 'color', 'page_selection': '1-3,5', 'sides': 'double', 'binding_type': 'spiral_binding', 'copies': 2}, 12, true),
        ['A4', 'Colour', 'Pages 1–3, 5 · 4 of 12 pages', 'Both sides', 'Spiral Binding', '2 copies'],
      );
      expect(describeItemSettings({'photo_size': 'passport_35x45', 'photo_finish': 'matte'}, null, false), ['Passport 35x45', 'Matte', '1 copy']);
      expect(describeItemSettings({'cover_color': 'green_file', 'golden_border': true, 'page_size': 'A4'}, 1, true), ['A4', 'Black & white', '1 page', 'Green File cover + golden border', '1 copy']);
      expect(describeItemSettings(null, 3, true), isEmpty);
      expect(describePageSelection('all', 12), 'All 12 pages');
      expect(describePageSelection('2-40', 12), 'Check the pages');
      expect(describePageSelection('1-3', null), 'Pages 1–3');
    });

    test('opening hours are India time; overnight hours wrap', () {
      // 03:30 UTC is 09:00 in India.
      final nine = DateTime.utc(2026, 12, 19, 3, 30);
      expect(isWithinShopHours('09:00:00', '21:00:00', now: nine), isTrue);
      expect(isWithinShopHours('09:30:00', '21:00:00', now: nine), isFalse);
      expect(isWithinShopHours('22:00:00', '06:00:00', now: DateTime.utc(2026, 12, 19, 18)), isTrue); // 23:30 IST
      expect(isWithinShopHours(null, '21:00:00', now: nine), isTrue);
      expect(shopOpensAt({'opening_time': '09:30:00', 'closing_time': '21:00:00'}, now: nine), '9:30 am');
      expect(shopOpensAt({'opening_time': '09:00:00', 'closing_time': '21:00:00'}, now: nine), isNull);
      expect(formatShopTime('13:05:00'), '1:05 PM');
    });

    test('badges', () {
      expect(shopPayoutBadge('completed').label, 'Paid');
      expect(shopPayoutBadge('failed', 'unknown').label, 'Processing');
      expect(shopPayoutBadge('failed').tone, StatusTone.danger);
      expect(couponBadge('used_up').label, 'Used up');
      expect(couponBadge('weird_state').label, 'Weird state');
      expect(refundBadge('processed').tone, StatusTone.success);
      expect(paymentBadge('captured').label, 'Paid');
    });
  });

  group('fees', () {
    const rates = FeeRates(gstPercent: 18, feePercent: 4.7);

    test('a ₹100 order, worked out like the API', () {
      final e = computeEarnings(100, rates);
      expect(e.gstIncluded, 15.25);
      expect(e.processingFee, 4.7);
      expect(e.vendorEarning, 95.3);
      expect(computeEarnings(-5, rates).vendorEarning, 0);
    });

    test('rounding is half up to the paisa', () {
      expect(roundPaise(1.005), 1.01);
      expect(roundPaise(2.344), 2.34);
      expect(roundPaise(2.345), 2.35);
    });

    test('percent, rupees and cycles', () {
      expect(formatPercent(4), '4%');
      expect(formatPercent(2.36), '2.36%');
      expect(formatPercent('0.5'), '0.5%');
      expect(formatPercent('x'), '—');
      expect(parseRupees('1,250.5'), 1250.5);
      expect(parseRupees('₹ 99'), 99);
      expect(parseRupees('12.345'), isNull);
      expect(parseRupees(''), isNull);
      expect(toPayoutCycle(15), 15);
      expect(toPayoutCycle('30'), 30);
      expect(toPayoutCycle(3), 7);
      expect(cycleLabel(1), 'Daily');
      expect(cycleShortLabel(15), '15 days');
      final schedule = {
        'gst_percent': 18,
        'gateway_fee_percent': '2',
        'cycles': [
          {'days': 7, 'fee_percent': 4.7},
        ],
      };
      expect(cycleRates(FeeSchedule.fromJson(schedule), 7)!.feePercent, 4.7);
      expect(cycleRates(FeeSchedule.fromJson(schedule), 1), isNull);
    });

    test('earnings breakdown with a shop offer and with PrintBot paying', () {
      final shopOffer = earningsLines(
        EarningsFigures.fromEarnings(computeEarnings(90, rates)),
        const BreakdownRates(feePercent: 4.7, cycle: 7),
        totalLabel: 'Customer paid',
        offer: const BreakdownOffer(code: 'SAVE10', fundedBy: 'shop', discount: 10, subtotal: 100),
      );
      expect(shopOffer.map((l) => l.key), ['price', 'offer', 'total', 'gst', 'fee', 'receive']);
      expect(shopOffer.first.amount, 100);
      expect(shopOffer[1].label, 'Your offer SAVE10');
      expect(shopOffer.firstWhere((l) => l.key == 'fee').hint, '4.7% of the price (weekly payouts). Payment charges and GST included.');
      final platform = earningsLines(
        EarningsFigures.fromOrder({'offer_discount': 20, 'vendor_earning': 70}, '80'),
        const BreakdownRates(),
        offer: const BreakdownOffer(code: 'PB20', fundedBy: 'platform', discount: 20),
      );
      expect(platform.map((l) => l.key).take(2), ['total', 'offer_discount']);
      expect(platform[1].label, 'Paid by PrintBot (offer PB20)');
      expect(platform.last.amount, 70);
    });

    test('where an order\'s money is', () {
      expect(earningNote({'status': 'COMPLETED', 'earnings': {}}).text, 'Included in your next payout.');
      expect(earningNote({'status': 'PRINTING', 'earnings': {}}).text, startsWith('Paid in your next payout once'));
      expect(earningNote({'status': 'REFUNDED', 'earnings': {}}).nothing, isTrue);
      expect(earningNote({'status': 'REFUNDED', 'earnings': {'settlement_id': 's1', 'vendor_earning': 18.6}}).text, 'Refunded after it was paid out, so ₹18.60 comes off your next payout.');
      final held = earningNote({'status': 'COMPLETED', 'earnings': {'payout_hold': 'Payment dispute open'}});
      expect(held.hold!.title, 'On hold');
      expect(held.hold!.text, "Payment dispute open. Kept out of payouts until it's sorted out.");
    });

    test('payout lines: sales + offers − fees − refunds taken back', () {
      expect(payoutLines({'amount': 100}), isNull);
      final lines = payoutLines({'amount': 150, 'gross_amount': 200, 'order_count': 3, 'gateway_fee': 4.72, 'commission': 7.8, 'commission_gst': 1.4, 'adjustments': -36, 'offer_discount': 0, 'payout_cycle': 7}, resultLabel: 'Paid to you')!;
      expect(lines.map((l) => l.key), ['sales', 'fee', 'adjustments', 'amount']);
      expect(lines.first.hint, '3 orders, prices include GST');
      expect(lines[1].hint, 'Weekly payouts. GST included.');
      expect(lines[1].amount, 13.92);
      expect(lines.last.label, 'Paid to you');
    });
  });

  group('prices', () {
    test('reads typed prices like the web dashboard', () {
      expect(readPrice('2').value, 2);
      expect(readPrice('1.10').value, 1.1);
      expect(readPrice('₹ 12').value, 12);
      expect(readPrice('1,00,000').value, 100000);
      expect(readPrice('1,5').value, 1.5);
      expect(readPrice('.5').value, 0.5);
      expect(readPrice('').error, 'Enter a price, or 0.');
      expect(readPrice('', 'Enter a price.').error, 'Enter a price.');
      expect(readPrice('-1').error, 'Enter 0 or more.');
      expect(readPrice('1.234').error, 'Use at most 2 decimals.');
      expect(readPrice('abc').error, 'Enter a price like 2 or 1.10.');
      expect(readPrice('100001').error, 'At most ₹1,00,000.');
    });

    test('keys and names of items a shop adds', () {
      expect(optionKeyFromLabel(' Glossy 130 GSM! '), 'glossy_130_gsm');
      expect(customerLabel('glossy_130_gsm'), 'Glossy 130 Gsm');
      expect(newItemNameError('A', const []), 'Enter a name (at least 2 characters).');
      expect(newItemNameError('!!', const []), 'Use letters or numbers in the name.');
      expect(newItemNameError('Matte bw', const []), "The name can't end with “bw”, “color” or “golden border”.");
      expect(newItemNameError('Comb binding', const ['comb_binding']), 'You already have one with this name.');
      expect(newItemNameError('Comb binding', const ['spiral']), isNull);
    });

    final paperSize = {
      'group': 'paper_size',
      'label': 'Paper size',
      'config': {'has_color_split': true},
      'items': [
        {'key': 'A4', 'label': 'A4', 'prices': {'bw': 2, 'color': 10}},
        {'key': 'A3', 'label': 'A3', 'prices': {'bw': '4.00', 'color': 20.5}},
      ],
    };
    final covers = {
      'group': 'hard_binding_file',
      'label': 'Covers',
      'config': {'has_golden_border': true},
      'items': [
        {'key': 'green_file', 'label': 'Green file', 'prices': {'base': 120, 'golden_border': 30}},
      ],
    };

    test('drafts from the saved list; "2" and "2.00" are the same price', () {
      final saved = [for (final item in paperSize['items']! as List) toDraft(paperSize, item as Map<String, dynamic>)];
      expect(priceFieldsFor(paperSize), [PriceField.bw, PriceField.color]);
      expect(priceFieldsFor(covers), [PriceField.base, PriceField.goldenBorder]);
      expect(saved[1].prices[PriceField.bw], '4');
      expect(saved[1].prices[PriceField.color], '20.50');
      expect(isDraftDirty(paperSize, saved, null), isFalse);
      final same = [saved[0].withPrice(PriceField.bw, '2.00'), saved[1]];
      expect(isDraftDirty(paperSize, saved, same), isFalse);
      expect(isPriceChanged(saved[0], same[0], PriceField.bw), isFalse);
      final changed = [saved[0].withPrice(PriceField.bw, '3'), saved[1]];
      expect(isDraftDirty(paperSize, saved, changed), isTrue);
      expect(isPriceChanged(saved[0], changed[0], PriceField.bw), isTrue);
      expect(isDraftDirty(paperSize, saved, [saved[0]]), isTrue);
    });

    test('validating a group builds the API payload', () {
      final saved = [for (final item in paperSize['items']! as List) toDraft(paperSize, item as Map<String, dynamic>)];
      final ok = validateGroup(paperSize, saved);
      expect(ok.errors, isEmpty);
      expect(ok.payload.first, {'option_group': 'paper_size', 'option_key': 'A4_bw', 'unit_price': 2});
      expect(ok.payload[3], {'option_group': 'paper_size', 'option_key': 'A3_color', 'unit_price': 20.5});

      final cover = toDraft(covers, (covers['items']! as List).first as Map<String, dynamic>);
      final added = newDraftItem(covers, 'Red file', {PriceField.base: '150', PriceField.goldenBorder: ''});
      final result = validateGroup(covers, [cover, added]);
      expect(result.payload.map((p) => p['option_key']), ['green_file', 'green_file_golden_border', 'red_file']);
      expect(result.errors['${added.uid}:golden_border'], 'Enter a price, or 0.');

      final dupe = newDraftItem(covers, 'Green file', {PriceField.base: '1', PriceField.goldenBorder: '0'});
      expect(validateGroup(covers, [cover, dupe]).errors['${dupe.uid}:label'], 'You already have one with this name.');
    });

    test('photo sizes carry photos per copy', () {
      final image = {
        'group': 'image',
        'label': 'Photo sizes',
        'items': [
          {'key': 'passport', 'label': 'Passport', 'prices': {'base': 60}, 'photos_per_copy': 8},
        ],
      };
      final draft = toDraft(image, (image['items']! as List).first as Map<String, dynamic>);
      expect(draft.photosPerCopy, '8');
      final payload = validateGroup(image, [draft]).payload.single;
      expect(payload['metadata'], {'photos_per_copy': 8, 'label': 'Passport'});
    });

    test('built-in keys and the A4 check', () {
      final keys = builtInKeys([
        {
          'group': 'binding',
          'items': [
            {'key': 'spiral'},
          ],
        },
      ])!;
      expect(keys['binding'], {'spiral'});
      expect(builtInKeys(null), isNull);
      final saved = [for (final item in paperSize['items']! as List) toDraft(paperSize, item as Map<String, dynamic>)];
      expect(paperSizePreview(saved, null), '10 black & white A4 pages: ₹20 (₹100 in colour).');
      expect(paperSizePreview(saved, (price) => computeEarnings(price, const FeeRates(gstPercent: 18, feePercent: 4.7)).vendorEarning),
          '10 black & white A4 pages: ₹20 (₹100 in colour). You receive ₹19.06.');
      expect(paperSizePreview([saved[0].withPrice(PriceField.bw, '0')], null), isNull);
      expect(groupCopy({'group': 'binding'}).noun, 'binding');
      expect(groupCopy({'group': 'paper_size'}).canAdd, isFalse);
      expect(groupCopy({'group': 'custom', 'label': 'Lamination', 'description': 'Per sheet.'}).footer, 'Per sheet.');
    });
  });

  group('stationery', () {
    test('rows from older payloads, stock and price rules', () {
      final row = StationeryRow.fromJson({'id': '1', 'name': 'Cobra file', 'category': 'BINDER', 'unit_price': '12.50', 'stock_qty': '-3', 'is_active': 1});
      expect(row.category, 'OTHER');
      expect(row.price, 12.5);
      expect(row.stock, 0);
      expect(row.active, isTrue);
      expect(categoryLabel('PEN'), 'Pens');
      expect(readStock('1,200'), 1200);
      expect(readStock('10000'), isNull);
      expect(readStock('2.5'), isNull);
      expect(stationeryPriceError('0'), 'Enter a price above ₹0.');
      expect(stationeryPriceError(''), 'Enter a price.');
      expect(stationeryPriceError('10'), isNull);
    });
  });

  group('offers', () {
    test('facts line', () {
      expect(couponFacts({'uses': 3, 'usage_limit': 100, 'discount_total': 120, 'listed': false, 'status': 'active', 'ends_at': '2026-12-31T18:29:59.999Z'}),
          '3 uses of 100 · ₹120 given · Code only · Ends 31 Dec 2026');
      expect(couponFacts({'uses': 1, 'discount_total': 0, 'listed': true, 'status': 'active'}), '1 use');
    });

    test('codes, amounts and dates', () {
      expect(cleanCouponCode('save 20!'), 'SAVE20');
      expect(readAmount('₹40'), 40);
      expect(readAmount('12.5%'), 12.5);
      expect(readAmount('12.555'), isNull);
      expect(readAmount(''), isNull);
      expect(readCount('25'), 25);
      expect(readCount('2.5'), isNull);
      final from = DateTime(2026, 12, 19, 15);
      expect(endsAt(EndChoice.monthEnd, from), DateTime(2026, 12, 31, 23, 59, 59, 999));
      expect(endsAt(EndChoice.week, from), DateTime(2026, 12, 26, 23, 59, 59, 999));
      expect(endsAt(EndChoice.month, from), DateTime(2027, 1, 19, 23, 59, 59, 999));
      expect(endsAt(EndChoice.none, from), isNull);
      expect(startsAt(StartChoice.nextMonth, from), DateTime(2027, 1, 1));
      expect(startsAt(StartChoice.tomorrow, from), DateTime(2026, 12, 20));
      expect(startsAt(StartChoice.now, from), isNull);
    });
  });

  screenTests();
  storeChecks();
}

// ---------------------------------------------------------------------------------------------- screens render

class _ShopSession extends SessionController {
  @override
  SessionState build() => const SessionState(
        status: SessionStatus.signedIn,
        accessToken: 'token',
        role: Role.vendor,
        user: {
          'id': 'u1',
          'first_name': 'Ravi',
          'vendor': {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'status': 'approved', 'is_open': 1, 'settlement_period': 7},
        },
      );

  @override
  Future<void> refreshProfile() async {}
}

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

/// Set by a test that needs a different board (reset after it).
List<Json>? _boardOrders;

/// Set by a test that needs the ticket in another status (reset after it).
String? _orderStatus;

final _openOrders = <Json>[
  {'id': 'order-0000-aaaaaa', 'status': 'PAID', 'customer_name': 'Asha Rao', 'item_count': 2, 'total_pages': 14, 'total_price': '40.00', 'service_type': 'NORMAL_PRINT', 'created_at': _ago(const Duration(hours: 20))},
  {'id': 'order-0000-bbbbbb', 'status': 'PAID', 'customer_name': 'Vikram', 'item_count': 1, 'total_price': 120, 'service_type': 'PASSPORT_PHOTOS', 'created_at': _ago(const Duration(hours: 2))},
  {'id': 'order-0000-cccccc', 'status': 'PRINTING', 'customer_name': 'Meera', 'item_count': 1, 'total_price': 60, 'service_type': 'HARD_BINDING', 'created_at': _ago(const Duration(hours: 23, minutes: 30))},
  {'id': 'order-0000-dddddd', 'status': 'READY', 'customer_name': 'Kabir', 'item_count': 1, 'total_price': 15, 'service_type': 'NORMAL_PRINT', 'created_at': _ago(const Duration(hours: 5))},
];

final _order = <String, dynamic>{
  'id': 'order-0000-aaaaaa',
  'status': 'PAID',
  'total_price': 90,
  'subtotal': 100,
  'coupon': {'code': 'SAVE10', 'funded_by': 'shop', 'discount': 10},
  'created_at': _ago(const Duration(hours: 20)),
  'service_type': 'NORMAL_PRINT',
  'customer': {'id': 'c1', 'first_name': 'Asha', 'last_name': 'Rao', 'phone': '+919876543210'},
  'items': [
    {'id': 'i1', 'file_id': 'f1', 'type': 'document', 'original_name': 'Thesis.pdf', 'page_count': 12, 'settings': {'page_size': 'A4', 'color': 'bw', 'copies': 2, 'sides': 'double', 'notes': 'Staple please'}},
    {'id': 'i2', 'file_id': 'f2', 'type': 'document', 'original_name': 'Notes.docx', 'page_count': 3, 'settings': {'page_size': 'A4', 'color': 'color'}},
  ],
  'stationery_items': [
    {'id': 's1', 'name': 'Cobra file', 'quantity': 2, 'unit_price': 10, 'line_total': 20},
  ],
  'earnings': {'payout_cycle': 7, 'fee_percent': 4.7, 'gst_included': 13.73, 'gateway_fee': 2.12, 'payout_amount': 87.88, 'commission': 3.52, 'commission_gst': 0.63, 'vendor_earning': 83.73},
  'invoices': <Json>[],
};

final _schedule = <String, dynamic>{
  'gst_percent': 18,
  'gateway_fee_percent': 2,
  'cycles': [
    for (final (days, label, rate) in [(1, 'Daily', 5.2), (7, 'Weekly', 4.7), (15, 'Every 15 days', 4), (30, 'Monthly', 3)]) {'days': days, 'label': label, 'fee_percent': rate},
  ],
};

class _FakePayouts extends PayoutsController {
  @override
  Future<PayoutPages> build() async => PayoutPages(total: 1, items: [
        {'id': 'p1', 'amount': 450.5, 'status': 'completed', 'period_start': '2026-12-01', 'period_end': '2026-12-07', 'paid_at': '2026-12-08T10:00:00Z', 'reference': 'UTR123', 'gross_amount': 500, 'order_count': 9, 'gateway_fee': 11.8, 'commission': 19.5, 'commission_gst': 3.51, 'payout_cycle': 7},
      ]);
}

class _NoSession implements SessionHooks {
  @override
  String? get accessToken => null;
  @override
  void onAccessToken(String token) {}
  @override
  void onSessionExpired() {}
}

/// Answers the shop's calls without a network.
class _FakeVendorApi extends VendorApi {
  _FakeVendorApi() : super(ApiClient(tokens: TokenStore(), session: _NoSession()));
  final calls = <String>[];

  @override
  Future<Json> verifyPickupCode(String otp) async {
    calls.add('verify $otp');
    if (otp != '482913') throw const ApiError(code: 'HTTP_400', message: 'That code is not right. 4 tries left.', status: 400);
    return {'verified': true, 'order_id': 'order-0000-dddddd', 'order_ref': '#DDDDDD', 'customer_name': 'Kabir Shah', 'item_count': 2};
  }

  @override
  Future<void> accept(String id) async => calls.add('accept $id');

  LabelSettings labels = const LabelSettings();

  @override
  Future<LabelSettings> labelSettings() async => labels;

  @override
  Future<LabelSettings> saveLabelSettings(LabelSettings settings) async {
    calls.add('labels ${settings.enabled} ${settings.widthMm}x${settings.heightMm}');
    return labels = settings;
  }

  @override
  Future<Json> order(String id) async => {..._order, 'id': id, 'status': 'READY', 'pickup_otp': '048213'};

  @override
  Future<void> markReady(String id) async => calls.add('ready $id');

  @override
  Future<void> markLabelsPrinted(List<String> orderIds) async => calls.add('labelled ${orderIds.join(',')}');

  @override
  Future<void> updateGroup(String group, List<Json> payload) async => calls.add('prices $group ${payload.length}');

  @override
  Future<Json> createOffer(Json payload) async {
    calls.add('offer ${payload['code']}');
    return {...payload, 'summary': '15% off'};
  }
}

final _api = _FakeVendorApi();
late final SharedPreferences _preferences;

final _overrides = [
  vendorApiProvider.overrideWithValue(_api),
  sessionProvider.overrideWith(_ShopSession.new),
  openVendorOrdersProvider.overrideWith((ref) async => _boardOrders ?? _openOrders),
  notificationHistoryProvider.overrideWith((ref, limit) async => const PageOf(items: [{'id': 'n1', 'read_at': null}], page: 1, limit: 20, total: 1)),
  shopHasPricesProvider.overrideWith((ref, id) async => false),
  vendorOrderProvider.overrideWith((ref, id) async => _orderStatus == null ? _order : {..._order, 'status': _orderStatus, if (_orderStatus == 'READY') 'pickup_otp': '048213'}),
  preferencesProvider.overrideWithValue(_preferences),
  vendorDashboardProvider.overrideWith((ref) async => {
        'summary': {'today_revenue': 1240, 'today_orders': 18, 'queue_waiting': 3, 'queue_processing': 2, 'new_orders_count': 3},
        'graphs': {
          'revenue_last_30_days': [for (var i = 0; i < 30; i++) {'date': DateTime(2026, 11, 20 + i).toIso8601String(), 'amount': i % 4 == 0 ? 0 : 100 + i * 7}],
          'orders_last_30_days': [for (var i = 0; i < 30; i++) {'date': DateTime(2026, 11, 20 + i).toIso8601String(), 'count': i % 3}],
        },
      }),
  payoutSummaryProvider.overrideWith((ref) async => {
        'payout_cycle': 7,
        'fee_percent': 4.7,
        'gst_percent': 18,
        'next_payout': {'amount': 932.4, 'orders': 11, 'deductions': 40, 'cycle_ends_at': '2026-12-21T18:29:59Z'},
        'later_payouts': [
          {'amount': 120, 'orders': 2, 'cycle_ends_at': '2026-12-31T18:29:59Z'},
        ],
        'on_hold': {'amount': 60, 'orders': 1},
        'in_progress': {'amount': 310, 'orders': 4},
        'awaiting_transfer': {'amount': 450.5, 'payouts': 1},
        'last_30_days': {'orders': 40, 'sales': 5000, 'gst_included': 762.71, 'gateway_fee': 118, 'commission': 195.28, 'commission_gst': 35.15, 'earnings': 4651.57},
      }),
  payoutsProvider.overrideWith(_FakePayouts.new),
  vendorPaymentsProvider.overrideWith((ref) async => [
        {'id': 'pay1', 'order_id': 'order-0000-aaaaaa', 'amount': 90, 'status': 'captured', 'paid_at': _ago(const Duration(hours: 3))},
        {'id': 'pay2', 'order_id': 'order-0000-eeeeee', 'amount': 40, 'status': 'captured', 'refund_status': 'pending', 'created_at': _ago(const Duration(days: 1))},
      ]),
  feesProvider.overrideWith((ref) async => FeeSchedule.fromJson(_schedule)),
  myOffersProvider.overrideWith((ref) async => [
        {'id': 'o1', 'code': 'SAVE20', 'status': 'active', 'is_active': true, 'summary': '20% off on orders of ₹100 or more, up to ₹40', 'uses': 3, 'usage_limit': 100, 'discount_total': 120, 'listed': true, 'ends_at': '2026-12-31T18:29:59Z'},
        {'id': 'o2', 'code': 'WELCOME', 'status': 'paused', 'is_active': false, 'summary': '₹10 off your first order', 'uses': 0, 'discount_total': 0, 'listed': false},
      ]),
  myServicesProvider.overrideWith((ref) async => [
        {'service_type': 'NORMAL_PRINT', 'is_enabled': true},
        {'service_type': 'STATIONERY_ITEMS', 'is_enabled': 0},
      ]),
  serviceTemplatesProvider.overrideWith((ref) async => [
        {
          'group': 'paper_size',
          'label': 'Paper size',
          'config': {'has_color_split': true},
          'items': [
            {'key': 'A4', 'label': 'A4', 'prices': {'bw': 2, 'color': 10}},
            {'key': 'A3', 'label': 'A3', 'prices': {'bw': 4, 'color': 20}},
          ],
        },
        {
          'group': 'binding',
          'label': 'Binding',
          'items': [
            {'key': 'spiral', 'label': 'Spiral', 'prices': {'base': 30}},
            {'key': 'comb_binding', 'label': 'Comb binding', 'prices': {'base': 25}},
          ],
        },
        {
          'group': 'hard_binding_file',
          'label': 'Covers',
          'config': {'has_golden_border': true},
          'items': [
            {'key': 'green_file', 'label': 'Green file', 'prices': {'base': 120, 'golden_border': 30}},
          ],
        },
      ]),
  builtInTemplatesProvider.overrideWith((ref) async => [
        {
          'group': 'binding',
          'items': [
            {'key': 'spiral'},
          ],
        },
      ]),
  myStationeryProvider.overrideWith((ref) async => [
        {'id': 's1', 'name': 'Cobra file', 'category': 'FILE', 'unit_price': '10.00', 'stock_qty': 12, 'is_active': true},
        {'id': 's2', 'name': 'Blue pen', 'category': 'PEN', 'unit_price': 5, 'stock_qty': 0, 'is_active': 1},
        {'id': 's3', 'name': 'Register', 'category': 'REGISTER', 'unit_price': 60, 'stock_qty': 3, 'is_active': false},
      ]),
];

Future<void> _pump(WidgetTester tester, String path, {Brightness brightness = Brightness.light, Size logicalSize = const Size(1080 / 2.625, 2400 / 2.625), double textScale = 1, PbDesign? design}) async {
  tester.view.physicalSize = logicalSize * 2.625;
  tester.view.devicePixelRatio = 2.625;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: path, routes: [
    GoRoute(path: '/board', builder: (_, _) => const VendorBoardScreen()),
    GoRoute(path: '/earnings', builder: (_, _) => const EarningsScreen()),
    GoRoute(path: '/vendor-order/:id', builder: (_, s) => VendorOrderScreen(orderId: s.pathParameters['id']!)),
    GoRoute(path: '/offers', builder: (_, _) => const OffersScreen()),
    GoRoute(path: '/prices', builder: (_, _) => const PricesScreen()),
    GoRoute(path: '/pickup-labels', builder: (_, _) => const PickupLabelsScreen()),
    GoRoute(path: '/stationery', builder: (_, _) => const StationeryScreen()),
    for (final other in ['/notifications', '/past-orders', '/order-file/:id'])
      GoRoute(path: other, builder: (_, s) => Scaffold(body: Text('route ${s.uri}'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: _overrides,
    child: MaterialApp.router(theme: buildTheme(brightness, design), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets a push or a sheet start, then finish its animation.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void screenTests() {
  group('screens render', () {
    testWidgets('board: header, counts, segments, rows with one action, swipe and verify sheet', (tester) async {
      await _pump(tester, '/board');
      expect(find.text('Sharma Xerox'), findsOneWidget);
      expect(find.text('Open for orders'), findsOneWidget);
      expect(find.text('Set your prices to get orders.'), findsOneWidget);
      expect(find.text('Set your prices'), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Vikram'), findsOneWidget);
      expect(find.text('Accept'), findsNWidgets(2));
      // The most urgent new order comes first.
      expect(tester.getTopLeft(find.text('Asha')).dy, lessThan(tester.getTopLeft(find.text('Vikram')).dy));
      expect(find.textContaining('left'), findsWidgets);

      // Swipe the first row: Accept and Reject appear behind it.
      await tester.drag(find.text('Asha'), const Offset(-400, 0));
      await _settle(tester);
      expect(find.text('Reject'), findsOneWidget);

      // The stage segments ("Printing 1").
      await tester.tap(find.textContaining('Printing').first);
      await _settle(tester);
      expect(find.text('Meera'), findsOneWidget);
      expect(find.text('Ready'), findsWidgets);

      await tester.tap(find.text('Verify code'));
      await _settle(tester);
      expect(find.text('Verify pickup code'), findsOneWidget);
      expect(find.text("1 order is ready. Enter the customer's code and we'll find the order."), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      await _finish(tester);
    });

    testWidgets('verify code: a wrong code says why, the right one hands over the order', (tester) async {
      await _pump(tester, '/board');
      await tester.tap(find.text('Verify code'));
      await _settle(tester);
      final field = find.descendant(of: find.byType(Opacity), matching: find.byType(TextField));
      await tester.enterText(field, '111111');
      await _settle(tester);
      expect(find.text('That code is not right. 4 tries left.'), findsOneWidget);
      await tester.enterText(field, '482913');
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Collected'), findsOneWidget);
      expect(find.text('Hand over #DDDDDD'), findsOneWidget);
      expect(find.text("Kabir's order (2 items) is marked as collected."), findsOneWidget);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.text('Collected'), findsNothing);
      await _finish(tester);
    });

    testWidgets('accepting from a row says so', (tester) async {
      await _pump(tester, '/board');
      await tester.tap(find.text('Accept').first);
      await _settle(tester);
      expect(_api.calls, contains('accept order-0000-aaaaaa'));
      expect(find.text('Accepted #AAAAAA'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('an empty board closes cleanly (sign-out before any order was acted on)', (tester) async {
      _boardOrders = const [];
      addTearDown(() => _boardOrders = null);
      await _pump(tester, '/board');
      expect(find.text('No new orders.'), findsOneWidget);
      await _finish(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('board in dark mode renders', (tester) async {
      await _pump(tester, '/board', brightness: Brightness.dark);
      expect(find.text('Sharma Xerox'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('earnings: a design file can hide the "Sales per day" chart', (tester) async {
      final design = PbDesign.fromJson(withValue(builtInDesignJson(), 'sections.earnings.sales_chart', false), version: 2, versionId: 'v2');
      await _pump(tester, '/earnings', design: design);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.widgetWithText(ListRow, '₹450.50'), 300, scrollable: scrollable);
      expect(find.text('Sales per day'), findsNothing);
      expect(find.byType(BarChart), findsNothing);
      expect(find.text('Last 30 days'), findsOneWidget, reason: 'only the chart goes');
      await _finish(tester);
    });

    testWidgets('earnings: next payout, stats, holds, last 30 days, chart, payouts, payments', (tester) async {
      await _pump(tester, '/earnings');
      expect(find.text('Next payout so far'), findsOneWidget);
      expect(find.text('₹932.40'), findsOneWidget);
      expect(find.text('Sales today'), findsOneWidget);
      expect(find.text('Not in the next payout'), findsOneWidget);
      expect(find.text('On hold'), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Sales per day'), 300, scrollable: scrollable);
      await tester.tap(find.text('30 days'));
      await _settle(tester);
      final payoutRow = find.widgetWithText(ListRow, '₹450.50');
      await tester.scrollUntilVisible(payoutRow, 300, scrollable: scrollable);
      await tester.tap(payoutRow);
      await _settle(tester);
      expect(find.text('Paid to you'), findsOneWidget);
      expect(find.text('UTR123'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      await tester.scrollUntilVisible(find.text('What you receive'), 300, scrollable: scrollable);
      await tester.tap(find.text('What you receive'));
      await _settle(tester);
      expect(find.text('From a ₹100 order'), findsOneWidget);
      expect(find.text('₹95.30'), findsWidgets);
      await _finish(tester);
    });

    testWidgets('ticket: facts, offer, notes, items, earning and the bottom bar', (tester) async {
      await _pump(tester, '/vendor-order/order-0000-aaaaaa');
      expect(find.textContaining('Documents · placed '), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Your offer SAVE10: −₹10'), findsOneWidget);
      expect(find.text('Notes from the customer'), findsOneWidget);
      expect(find.text('Accept order'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Notes.docx'), 300, scrollable: scrollable);
      // A new order: its files open (view only) so the shop can check them before accepting or rejecting it.
      expect(find.text('Open'), findsNWidgets(2));
      expect(find.text('Accept the order to see its files.'), findsNothing);
      expect(find.text(checkBeforeAcceptNote), findsOneWidget);
      expect(find.text('To print, open this order in the PrintBot web dashboard on the shop computer.'), findsNothing);
      expect(find.bySemanticsLabel('Open Thesis.pdf'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Your earning'), 300, scrollable: scrollable);
      await tester.scrollUntilVisible(find.text('Share print ticket'), 300, scrollable: scrollable);
      await tester.tap(find.text('Reject'));
      await _settle(tester);
      expect(find.text('Reason'), findsOneWidget);
      await tester.tap(find.text('Reject and refund'));
      await _settle(tester);
      expect(find.text('Tell the customer why in a few words.'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('ticket of an accepted order: Open on every file, Word included, through a view session', (tester) async {
      _orderStatus = 'ACCEPTED';
      addTearDown(() => _orderStatus = null);
      await _pump(tester, '/vendor-order/order-0000-aaaaaa');
      expect(find.text('Start printing'), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Notes.docx'), 300, scrollable: scrollable);
      expect(find.text('Open'), findsNWidgets(2));
      expect(find.text(checkBeforeAcceptNote), findsNothing);
      expect(find.text('To print, open this order in the PrintBot web dashboard on the shop computer.'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Open Notes.docx'));
      await _settle(tester);
      expect(find.text('route /order-file/f2?orderId=order-0000-aaaaaa'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('ticket once ready: the files are closed, no Open', (tester) async {
      _orderStatus = 'READY';
      addTearDown(() => _orderStatus = null);
      await _pump(tester, '/vendor-order/order-0000-aaaaaa');
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Notes.docx'), 300, scrollable: scrollable);
      expect(find.text('Open'), findsNothing);
      expect(find.text(checkBeforeAcceptNote), findsNothing);
      await _finish(tester);
    });

    testWidgets('pickup labels: the code on the board and the ticket, set up, printed and marked', (tester) async {
      _orderStatus = 'READY';
      _boardOrders = [
        {..._order, 'id': 'order-0000-dddddd', 'status': 'READY', 'pickup_otp': '048213', 'customer_name': 'Kabir'},
      ];
      final printed = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(printChannel, (call) async {
        printed.add(call.arguments as Map);
        return true;
      });
      addTearDown(() {
        _orderStatus = null;
        _boardOrders = null;
        _api.labels = const LabelSettings();
        Toasts.queue.value = const [];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(printChannel, null);
      });

      // Without a label printer: the code is there, no reminder.
      await _pump(tester, '/board');
      await tester.tap(find.textContaining('Ready').first);
      await _settle(tester);
      expect(find.text('Code 048 213'), findsOneWidget);
      expect(find.textContaining('no pickup label'), findsNothing);
      await _finish(tester);

      await _pump(tester, '/vendor-order/order-0000-aaaaaa');
      expect(find.text('048 213'), findsOneWidget);
      expect(find.text('Print label'), findsNothing);
      await tester.tap(find.text('Have a label printer? Print it on a sticker'));
      await _settle(tester);
      // The switch shows the sizes; a size is saved at once; another size needs sensible numbers.
      await tester.tap(find.byType(PbSwitch));
      await _settle(tester);
      expect(_api.calls.last, 'labels true 50.0x25.0');
      await tester.tap(find.text('62 × 29 mm'));
      await _settle(tester);
      expect(_api.calls.last, 'labels true 62.0x29.0');
      await tester.ensureVisible(find.text('Another size'));
      await tester.tap(find.text('Another size'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField).first, '5');
      await tester.ensureVisible(find.text('Save size'));
      await tester.tap(find.text('Save size'));
      await _settle(tester);
      expect(find.text('Width 25–210 mm, height 15–300 mm.'), findsOneWidget);
      expect(_api.calls.last, 'labels true 62.0x29.0');
      await tester.enterText(find.byType(TextField).first, '60,5');
      await tester.tap(find.text('Save size'));
      await _settle(tester);
      expect(_api.calls.last, 'labels true 60.5x29.0');
      await _finish(tester);

      // With one: the board counts the packages without a sticker and prints them.
      await _pump(tester, '/board');
      await tester.tap(find.textContaining('Ready').first);
      await _settle(tester);
      expect(find.text('1 ready order has no pickup label'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Print label'));
        for (var i = 0; i < 100 && !_api.calls.last.startsWith('labelled'); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump();
        }
      });
      expect(_api.calls.last, 'labelled order-0000-dddddd');
      expect(printed.single['name'], 'PrintBot label #DDDDDD');
      await _settle(tester);
      expect(find.text('Label for #DDDDDD sent to the printer'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('sharing a label hands over a picture with a name, and marks it once it went somewhere', (tester) async {
      _api.labels = const LabelSettings(enabled: true);
      final folder = Directory.systemTemp.createTempSync('labels');
      final messenger = tester.binding.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      var answer = 'com.printer.app/.Share';
      final shared = <String>[];
      messenger.setMockMethodCallHandler(paths, (_) async => folder.path);
      messenger.setMockMethodCallHandler(share, (call) async {
        final path = ((call.arguments as Map)['paths'] as List).single as String;
        shared.add(path.split('/').last);
        expect(File(path).lengthSync(), greaterThan(1000));
        return answer;
      });
      addTearDown(() {
        _api.labels = const LabelSettings();
        Toasts.queue.value = const [];
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(share, null);
        folder.deleteSync(recursive: true);
      });
      await _pump(tester, '/pickup-labels');
      final container = ProviderScope.containerOf(tester.element(find.byType(PickupLabelsScreen)));
      _api.calls.clear();
      await tester.runAsync(() => shareLabel(container, 'order-0000-dddddd'));
      expect(shared, ['label-DDDDDD.png']);
      expect(_api.calls, ['labelled order-0000-dddddd']);
      // Closed without choosing an app: still without its label. Nothing is left behind.
      answer = '';
      await tester.runAsync(() => shareLabel(container, 'order-0000-dddddd'));
      expect(_api.calls, hasLength(1));
      expect(folder.listSync(), isEmpty);
      await _finish(tester);
    });

    testWidgets('closing the print screen leaves the order without a label; a printer that fails says so', (tester) async {
      _api.labels = const LabelSettings(enabled: true);
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() {
        _api.labels = const LabelSettings();
        messenger.setMockMethodCallHandler(printChannel, null);
        // Shown in real time (runAsync): still there for the next test otherwise.
        Toasts.queue.value = const [];
      });
      await _pump(tester, '/pickup-labels');
      final container = ProviderScope.containerOf(tester.element(find.byType(PickupLabelsScreen)));
      _api.calls.clear();
      messenger.setMockMethodCallHandler(printChannel, (_) async => false);
      await tester.runAsync(() => printLabels(container, ['order-0000-dddddd']));
      expect(_api.calls, isEmpty);
      messenger.setMockMethodCallHandler(printChannel, (_) async => throw PlatformException(code: 'PRINT_FAILED'));
      await tester.runAsync(() => printLabels(container, ['order-0000-dddddd']));
      await _settle(tester);
      expect(_api.calls, isEmpty);
      expect(find.text("The label didn't print"), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('offers: list, actions sheet and the form', (tester) async {
      await _pump(tester, '/offers');
      expect(find.text('SAVE20'), findsOneWidget);
      expect(find.text('1 offer running'), findsOneWidget);
      await tester.tap(find.text('SAVE20'));
      await _settle(tester);
      expect(find.text('Pause'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      await _settle(tester);
      expect(find.text('Edit SAVE20'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      await tester.tap(find.text('New offer').first);
      await _settle(tester);
      await tester.tap(find.text('Create offer'));
      await _settle(tester);
      expect(find.text('Use 4 to 20 letters and digits.'), findsOneWidget);
      await tester.enterText(find.descendant(of: find.widgetWithText(PbTextField, 'Code'), matching: find.byType(TextField)), 'fest 15');
      await tester.enterText(find.descendant(of: find.widgetWithText(PbTextField, 'Percent off'), matching: find.byType(TextField)), '15');
      await tester.tap(find.text('Create offer'));
      await _settle(tester);
      expect(_api.calls, contains('offer FEST15'));
      expect(find.text('FEST15 created'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('prices: services, stationery row, groups, draft bar and leave guard', (tester) async {
      await _pump(tester, '/prices');
      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Stationery items'), findsOneWidget);
      expect(find.text('2 shown'), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Paper sizes'), 300, scrollable: scrollable);
      expect(find.textContaining('10 black & white A4 pages: ₹20 (₹100 in colour).'), findsOneWidget);
      final a4 = find.byType(TextField).first;
      await tester.enterText(a4, '3');
      await _settle(tester);
      expect(find.text('Save prices'), findsOneWidget);
      expect(find.text('Unsaved changes in paper sizes.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Comb binding'), 300, scrollable: scrollable);
      // Android's Back with unsaved prices asks first.
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await _settle(tester);
      await tester.tap(find.text('Save prices'));
      await _settle(tester);
      expect(_api.calls, contains('prices paper_size 4'));
      expect(find.text('Prices saved'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('stationery: categories, out of stock, hidden, service off banner', (tester) async {
      await _pump(tester, '/stationery');
      expect(find.text("Customers can't see your stationery"), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text('Out of stock'), findsOneWidget);
      expect(find.text('1 out of stock'), findsOneWidget);
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Hidden from customers'), 300, scrollable: scrollable);
      await tester.tap(find.text('Cobra file'));
      await _settle(tester);
      expect(find.text('Edit Cobra file'), findsOneWidget);
      await tester.enterText(find.descendant(of: find.widgetWithText(PbTextField, 'In stock'), matching: find.byType(TextField)), '40');
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await _settle(tester);
      expect(find.text('Edit Cobra file'), findsNothing);
      await _finish(tester);
    });
  });
}

/// The checks the stores' reviews and pre-launch reports run (Google's Accessibility Scanner, Apple's guidelines):
/// text contrast, 48 dp Android and 44 pt iOS tap targets, labelled tap targets, in light and dark; 200% text without
/// overflow; and the tablet layout (side-by-side board and ticket).
void storeChecks() {
  // With the built-in design, and with a published design file (test/fixtures/design_teal.json) whose touch targets
  // must still be 48 dp.
  for (final (designName, design) in [('', null), (', with a published design', tealDesign())]) {
    group('store checks$designName', () {
      // The Prices screen looks for this phone's legal-document key; tests have no keychain.
      setUp(() => FlutterSecureStorage.setMockInitialValues({}));
      const screens = ['/board', '/earnings', '/vendor-order/order-0000-aaaaaa', '/prices'];
      for (final brightness in Brightness.values) {
        for (final path in screens) {
          testWidgets('$path in ${brightness.name}: contrast, tap targets, labels', (tester) async {
            final semantics = tester.ensureSemantics();
            await _pump(tester, path, brightness: brightness, design: design);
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
          await _pump(tester, path, textScale: 2, design: design);
          expect(tester.takeException(), isNull);
          await _finish(tester);
        });
      }
      testWidgets('tablet: the board and the open order side by side', (tester) async {
        await _pump(tester, '/board', logicalSize: const Size(1280, 800));
        expect(find.text('Choose an order'), findsOneWidget);
        expect(find.byType(VerticalDivider), findsOneWidget);
        await tester.tap(find.text('Asha').first);
        await _settle(tester);
        expect(find.textContaining('Documents · placed '), findsOneWidget, reason: 'the ticket opens in the right pane, not as a new screen');
        expect(find.byType(VendorBoardScreen), findsOneWidget);
        await _finish(tester);
      });
    });
  }
}
