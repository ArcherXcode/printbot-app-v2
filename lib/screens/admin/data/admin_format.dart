/// Admin copy formats: the shared ones (money "₹1,23,456.00", dates "24 Oct 2026, 15:42", dense rows "15:42") are in
/// lib/core/format.dart, re-exported here; these few are the admin console's own.
library;

import '../../../core/format.dart';

export '../../../core/format.dart';

/// A whole count from a number or string, or null.
int? toCount(Object? value) => toFiniteNumber(value)?.round();

/// "24 Oct" (`Sept` for September, as en-IN writes it).
String dayMonth(DateTime date) => shortDay(date.toIso8601String());

/// "15:42".
String clock24(DateTime date) => '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

/// "payment_failed" → "Payment failed".
String sentenceCase(Object? value) {
  final text = '${value ?? ''}'.replaceAll('_', ' ');
  return text.isEmpty ? '' : text[0].toUpperCase() + text.substring(1);
}
