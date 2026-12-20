/// Non-order status badges (expoPrintbotApp lib/status/badges.ts, design language §3.4): the same mapping for every
/// role (payments, refunds, shops, accounts, payouts, support tickets, coupons) and the audit log's actions in words.
library;

import 'status.dart';

/// A status pill's words and tone.
typedef BadgeSpec = ({String label, StatusTone tone});

String _humanize(String value) {
  final text = value.replaceAll('_', ' ').trim();
  return text.isEmpty ? 'Unknown' : text[0].toUpperCase() + text.substring(1).toLowerCase();
}

const Map<String, BadgeSpec> _payment = {
  'paid': (label: 'Paid', tone: StatusTone.success),
  'captured': (label: 'Paid', tone: StatusTone.success),
  'created': (label: 'Awaiting payment', tone: StatusTone.neutral),
  'pending': (label: 'Awaiting payment', tone: StatusTone.neutral),
  'failed': (label: 'Failed', tone: StatusTone.danger),
  'refunded': (label: 'Refunded', tone: StatusTone.neutral),
};

const Map<String, BadgeSpec> _refund = {
  'pending': (label: 'Refund pending', tone: StatusTone.warning),
  'processing': (label: 'Refund pending', tone: StatusTone.warning),
  'processed': (label: 'Refunded', tone: StatusTone.success),
  'failed': (label: 'Refund failed', tone: StatusTone.danger),
  'rejected': (label: 'Refund declined', tone: StatusTone.neutral),
};

const Map<String, BadgeSpec> _shop = {
  'pending': (label: 'Pending review', tone: StatusTone.warning),
  'approved': (label: 'Active', tone: StatusTone.success),
  'rejected': (label: 'Rejected', tone: StatusTone.danger),
  'suspended': (label: 'Suspended', tone: StatusTone.danger),
};

const Map<String, BadgeSpec> _account = {
  'active': (label: 'Active', tone: StatusTone.success),
  'suspended': (label: 'Suspended', tone: StatusTone.danger),
};

const Map<String, BadgeSpec> _payout = {
  'pending': (label: 'Scheduled', tone: StatusTone.neutral),
  'processing': (label: 'Processing', tone: StatusTone.accent),
  'completed': (label: 'Paid', tone: StatusTone.success),
  'manual_paid': (label: 'Paid', tone: StatusTone.success),
  'failed': (label: 'Failed', tone: StatusTone.danger),
  'manual_required': (label: 'Pay manually', tone: StatusTone.warning),
  'unknown': (label: 'Outcome unknown', tone: StatusTone.warning),
};

const Map<String, BadgeSpec> _ticket = {
  'open': (label: 'Open', tone: StatusTone.accent),
  'reopened': (label: 'Reopened', tone: StatusTone.accent),
  'in_progress': (label: 'In progress', tone: StatusTone.accent),
  'waiting_user': (label: 'Waiting for customer', tone: StatusTone.warning),
  'resolved': (label: 'Resolved', tone: StatusTone.success),
  'closed': (label: 'Closed', tone: StatusTone.neutral),
};

/// Coupon and offer status (computed by the API): an end date or a full limit wins over a pause.
const Map<String, BadgeSpec> _coupon = {
  'active': (label: 'Active', tone: StatusTone.success),
  'scheduled': (label: 'Scheduled', tone: StatusTone.accent),
  'paused': (label: 'Paused', tone: StatusTone.warning),
  'used_up': (label: 'Used up', tone: StatusTone.neutral),
  'ended': (label: 'Ended', tone: StatusTone.neutral),
};

BadgeSpec _lookup(Map<String, BadgeSpec> table, Object? value) {
  final key = '${value ?? ''}'.toLowerCase();
  return table[key] ?? (label: _humanize(key), tone: StatusTone.neutral);
}

BadgeSpec paymentBadge(Object? status) => _lookup(_payment, status);
BadgeSpec refundBadge(Object? status) => _lookup(_refund, status);
BadgeSpec shopBadge(Object? status) => _lookup(_shop, status);
BadgeSpec accountBadge(Object? status) => _lookup(_account, status ?? 'active');
BadgeSpec ticketBadge(Object? status) => _lookup(_ticket, status);
BadgeSpec couponBadge(Object? status) => _lookup(_coupon, status);

/// Payouts carry `status` (pending | processing | completed | failed) and `payout_status` (manual_required,
/// manual_paid, unknown: RazorpayX never answered, …). The payout status wins when it says more.
BadgeSpec payoutBadge(Object? status, [Object? payoutStatus]) {
  final payout = '${payoutStatus ?? ''}'.toLowerCase();
  if (payout == 'manual_required' || payout == 'manual_paid' || payout == 'unknown') return _lookup(_payout, payout);
  return _lookup(_payout, status);
}

/// A shop's own payout (`/vendor/settlements`): Paid = completed, Processing = pending/processing, Failed = failed. The
/// shop never sees "Pay manually" (an internal admin state), nor "Failed" while the outcome is unknown.
BadgeSpec shopPayoutBadge(Object? status, [Object? payoutStatus]) {
  final key = '${payoutStatus ?? ''}'.toLowerCase() == 'unknown' ? 'processing' : '${status ?? ''}'.toLowerCase();
  if (key == 'completed') return (label: 'Paid', tone: StatusTone.success);
  if (key == 'failed') return (label: 'Failed', tone: StatusTone.danger);
  return (label: 'Processing', tone: StatusTone.accent);
}

const _audit = <String, String>{
  'vendor.approve': 'Approved shop',
  'vendor.reject': 'Rejected shop',
  'vendor.suspend': 'Suspended shop',
  'vendor.reinstate': 'Reinstated shop',
  'user.suspend': 'Suspended customer',
  'user.reinstate': 'Reinstated customer',
  'order.refund': 'Refunded order',
  'refund.retry': 'Retried refund',
  'refund.decline': 'Declined refund',
  'settlement.mark_paid': 'Marked payout as paid',
  'order.release_payout_hold': 'Let held order into payouts',
  'fees.update': 'Changed shop fees',
  'coupon.create': 'Created coupon',
  'coupon.update': 'Changed coupon',
  'coupon.delete': 'Removed coupon',
};

/// Audit actions in plain words.
String auditActionLabel(Object? action) {
  final key = '${action ?? ''}';
  return _audit[key] ?? _humanize(key.replaceAll('.', ' '));
}
