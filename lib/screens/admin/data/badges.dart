/// Admin-only status helpers; the badges themselves are lib/data/badges.dart.
library;

import '../../../core/api/json.dart';

/// Server reason codes in plain words ("AUTO_REFUND_DUPLICATE_PAYMENT" → "Duplicate payment").
String plainReason(String reason) {
  if (reason == 'AUTO_REFUND_DUPLICATE_PAYMENT') return 'Duplicate payment';
  if (RegExp(r'^[A-Z_]+$').hasMatch(reason)) {
    final words = reason.replaceAll('_', ' ').toLowerCase();
    return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
  }
  return reason;
}

/// Put on hold in the cPanel and not paid yet.
bool payoutHeld(Json payout) => payout['approval'] == 'held' && payout['status'] != 'completed';

/// Why a payout can't be marked as paid by hand (the API refuses it), or null when it can: nobody should pay it twice.
String? payoutBlocked(Json payout) {
  if (payoutHeld(payout)) return "This payout is on hold. Release the hold in the cPanel before paying it.";
  final payoutStatus = payout['payout_status'];
  if (payoutStatus == 'unknown') {
    return "RazorpayX didn't answer, so the money may have been sent. PrintBot keeps asking; you can't mark it as paid until it knows.";
  }
  final hasPayoutStatus = payoutStatus is String && payoutStatus.isNotEmpty;
  final byHand = payoutStatus == 'manual_required' || payoutStatus == 'failed' || (!hasPayoutStatus && payout['status'] != 'processing');
  return byHand ? null : "RazorpayX is sending this payout, so it can't be marked as paid by hand.";
}
