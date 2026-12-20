import 'package:flutter/services.dart';

import '../../data/models.dart';

export 'quote.dart' show CouponOutcome, DraftQuoteController, draftQuoteProvider;

/// Coupons and offers at checkout (expoPrintbotApp components/checkout/Offers.tsx, lib/checkout/useDraftQuote.ts). The
/// code is tried with `DraftQuoteController.apply` and kept only when the quote applies it; the screens are in
/// lib/screens/customer/checkout/offers.dart.

/// Codes have 4 to 20 letters and digits.
const minCouponLength = 4;
const maxCouponLength = 20;

/// Types a code the way it's kept: capitals and digits only, at most 20 (`cleanCouponCode(value).slice(0, 20)`).
class CouponCodeFormatter extends TextInputFormatter {
  const CouponCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var clean = cleanCouponCode(newValue.text);
    if (clean.length > maxCouponLength) clean = clean.substring(0, maxCouponLength);
    if (clean == newValue.text) return newValue;
    return TextEditingValue(text: clean, selection: TextSelection.collapsed(offset: clean.length));
  }
}
