/// Order statuses as the apps word them (expoPrintbotApp lib/orders/status.ts and design language §3.4).
library;

enum StatusTone { accent, success, neutral, warning, danger }

enum Audience { customer, vendor, admin }

const _customerLabels = {
  'CREATED': 'Awaiting payment',
  'PAID': 'Waiting for the shop',
  'ACCEPTED': 'Accepted',
  'PRINTING': 'Printing',
  'READY': 'Ready to collect',
  'COMPLETED': 'Collected',
  'UNCOLLECTED': 'Not collected',
  'REFUND_PENDING': 'Refund in progress',
  'REFUNDED': 'Refunded',
  'EXPIRED': 'Expired',
  'REJECTED': 'Cancelled',
};

const _vendorLabels = {
  'CREATED': 'Awaiting payment',
  'PAID': 'New',
  'ACCEPTED': 'Accepted',
  'PRINTING': 'Printing',
  'READY': 'Ready',
  'COMPLETED': 'Collected',
  'UNCOLLECTED': 'Not collected',
  'REFUND_PENDING': 'Refund pending',
  'REFUNDED': 'Refunded',
  'EXPIRED': 'Expired',
  'REJECTED': 'Rejected',
};

const _tones = {
  'PAID': StatusTone.accent,
  'ACCEPTED': StatusTone.accent,
  'PRINTING': StatusTone.accent,
  'READY': StatusTone.success,
  'COMPLETED': StatusTone.neutral,
  'UNCOLLECTED': StatusTone.warning,
  'REFUND_PENDING': StatusTone.warning,
  'REFUNDED': StatusTone.neutral,
  'EXPIRED': StatusTone.neutral,
  'REJECTED': StatusTone.neutral,
};

const activeStatuses = ['PAID', 'ACCEPTED', 'PRINTING', 'READY'];
const pastStatuses = ['COMPLETED', 'UNCOLLECTED', 'REFUND_PENDING', 'REFUNDED', 'EXPIRED'];
const trackerSteps = ['Paid', 'Accepted', 'Printing', 'Ready', 'Collected'];

String normalizeStatus(Object? status) => '${status ?? ''}'.toUpperCase();

String orderStatusLabel(Object? status, [Audience audience = Audience.customer]) {
  final key = normalizeStatus(status);
  final labels = audience == Audience.customer ? _customerLabels : _vendorLabels;
  if (labels[key] != null) return labels[key]!;
  if (key.isEmpty) return 'Unknown';
  final words = key.replaceAll('_', ' ').toLowerCase();
  return words[0].toUpperCase() + words.substring(1);
}

StatusTone orderStatusTone(Object? status) => _tones[normalizeStatus(status)] ?? StatusTone.neutral;

bool isActiveStatus(Object? status) => activeStatuses.contains(normalizeStatus(status));

bool isCancelledStatus(Object? status) => const ['REFUND_PENDING', 'REFUNDED', 'EXPIRED', 'REJECTED'].contains(normalizeStatus(status));

/// Statuses after which an order no longer changes: nothing to poll for.
const finalOrderStatuses = {'COMPLETED', 'REFUNDED', 'UNCOLLECTED'};

bool isFinalOrderStatus(Object? status) => finalOrderStatuses.contains(normalizeStatus(status));

/// 1-based step on the order tracker (0 for cancelled orders).
int trackerStep(Object? status) => switch (normalizeStatus(status)) {
      'PAID' => 1,
      'ACCEPTED' => 2,
      'PRINTING' => 3,
      'READY' || 'UNCOLLECTED' => 4,
      'COMPLETED' => 5,
      _ => 0,
    };

/// The shop's deadline (lib/orders/status.ts `orderDeadline`): 24 h after payment unless the API sends `expiry_at`.
DateTime? orderDeadline(Map<String, dynamic> order) {
  final expiry = order['expiry_at'] is String ? DateTime.tryParse(order['expiry_at'] as String)?.toLocal() : null;
  if (expiry != null) return expiry;
  final created = order['created_at'] is String ? DateTime.tryParse(order['created_at'] as String)?.toLocal() : null;
  return created?.add(const Duration(hours: 24));
}

enum DeadlineTone { neutral, warning, danger }

/// How urgent the time left is (§6): warning under 6 h, danger under 1 h.
DeadlineTone deadlineTone(Duration left) {
  if (left < const Duration(hours: 1)) return DeadlineTone.danger;
  if (left < const Duration(hours: 6)) return DeadlineTone.warning;
  return DeadlineTone.neutral;
}
