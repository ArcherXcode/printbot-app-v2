/// Offers and coupons for the people who manage them: shops (their own offers) and admins (PrintBot's coupons and
/// every shop's offers). expoPrintbotApp components/coupons/CouponRows.tsx `couponFacts` and the date and number rules of
/// CouponFormSheet.tsx. The code cleaner is lib/data/models.dart `cleanCouponCode` (checkout uses it too).
library;

import '../../core/api/json.dart';
import '../../core/format.dart';

/// "3 uses of 100 · ₹120 given · Code only · Ends 31 Dec 2026"; admin passes `formatMoneyFixed` ("₹120.00").
String couponFacts(Json coupon, [String Function(Object?) format = formatPrice]) {
  final status = coupon['status'];
  final usageLimit = asInt(coupon['usage_limit']);
  final given = toFiniteNumber(coupon['discount_total']) ?? 0;
  return [
    '${pluralize(asInt(coupon['uses']) ?? 0, 'use')}${usageLimit != null && usageLimit != 0 ? ' of $usageLimit' : ''}',
    given > 0 ? '${format(given)} given' : null,
    asBool(coupon['listed']) == true ? null : 'Code only',
    status == 'scheduled' && asString(coupon['starts_at']) != null ? 'Starts ${formatDate(coupon['starts_at'])}' : null,
    asString(coupon['ends_at']) != null ? '${status == 'ended' ? 'Ended' : 'Ends'} ${formatDate(coupon['ends_at'])}' : null,
  ].whereType<String>().join(' · ');
}

enum StartChoice { keep, now, tomorrow, week, nextMonth }

enum EndChoice { keep, none, week, month, monthEnd }

/// The start of the chosen day; null to start right away. [StartChoice.keep] isn't sent.
DateTime? startsAt(StartChoice choice, [DateTime? clock]) {
  final now = clock ?? DateTime.now();
  return switch (choice) {
    StartChoice.keep || StartChoice.now => null,
    StartChoice.nextMonth => DateTime(now.year, now.month + 1, 1),
    StartChoice.week => DateTime(now.year, now.month, now.day + 7),
    StartChoice.tomorrow => DateTime(now.year, now.month, now.day + 1),
  };
}

/// The end of the chosen day counted from [from] (when it starts); null for no end date. [EndChoice.keep] isn't sent.
DateTime? endsAt(EndChoice choice, DateTime from) {
  final day = switch (choice) {
    EndChoice.keep || EndChoice.none => null,
    EndChoice.week => DateTime(from.year, from.month, from.day + 7),
    EndChoice.month => DateTime(from.year, from.month + 1, from.day),
    EndChoice.monthEnd => DateTime(from.year, from.month + 1, 0),
  };
  return day == null ? null : DateTime(day.year, day.month, day.day, 23, 59, 59, 999);
}

/// Rupees or a percentage with up to two decimals ("₹20", "12.5%"); null when empty or not a number.
double? readAmount(String value) {
  final clean = value.trim().replaceFirst(RegExp('^₹'), '').replaceFirst(RegExp(r'%$'), '');
  if (!RegExp(r'^\d{1,6}(\.\d{0,2})?$').hasMatch(clean)) return null;
  return double.parse(clean.endsWith('.') ? '${clean}0' : clean);
}

int? readCount(String value) {
  final clean = value.trim();
  return RegExp(r'^\d{1,7}$').hasMatch(clean) ? int.parse(clean) : null;
}
