import 'package:flutter/widgets.dart' show IconData;
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/jwt.dart';
import '../../../core/auth/session.dart';
import '../../../core/offline/cache_policy.dart';
import '../../../core/offline/read_through.dart';
import '../../../data/badges.dart';
import '../../../data/status.dart';
import '../../../features/orders/common.dart';
import '../orders/order_format.dart';

/// Support conversations (expoPrintbotApp lib/assetHooksApis/support/* and lib/support/tickets.ts).

/// expoPrintbotApp lib/legal/policies.ts `SUPPORT_CONTACT` (also in assets/legal/policies.json).
const supportEmail = 'support@printbot.cloud';
const supportHours = 'Monday–Friday 9:00 AM – 6:00 PM IST; Saturday 10:00 AM – 4:00 PM IST';

/// `GET /support/tickets?page=1&limit=50`: the person's conversations (a shop also gets its customers' questions).
final supportTicketsProvider = FutureProvider.autoDispose<PageOf<Json>>(
  (ref) {
    final api = ref.watch(apiClientProvider);
    return readThrough(
      ref,
      supportTicketsSlot,
      () async => PageOf.fromJson(await api.get('/support/tickets', query: {'page': 1, 'limit': 50}), (json) => json),
      encode: encodeJsonPage,
      decode: decodeJsonPage,
    );
  },
  retry: listRetry,
);

const supportTicketsSlot = CacheSlot(CacheKind.supportTickets, 'list');

/// `GET /support/tickets/:id`: one conversation with its messages. The screen checks every 15 s while open.
final supportTicketProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => asJson(await ref.watch(apiClientProvider).get('/support/tickets/${Uri.encodeComponent(id)}')),
  retry: queryRetry,
);

Future<Json> createSupportTicket(ApiClient api, Json payload) async => asJson(await api.post('/support/tickets', payload));

Future<void> replySupportTicket(ApiClient api, String ticketId, String message) =>
    api.post('/support/tickets/${Uri.encodeComponent(ticketId)}/reply', {'message': message});

Future<void> updateSupportTicketStatus(ApiClient api, String ticketId, String status) =>
    api.post('/support/tickets/${Uri.encodeComponent(ticketId)}/status', {'status': status});

/// Print problems, delays, wrong items and pickup codes are about one order: customers must send `order_id` for those.
const orderLinkedCategories = ['print_quality', 'delay', 'wrong_item', 'otp_issue'];

/// Who is looking at a ticket: the API shows shops their customers' questions next to their own requests.
typedef TicketViewer = ({String? userId, Role? role});

/// True for the person who asked. A shop helps with the other ones: its customers' questions about their orders.
bool isOwnTicket(Json ticket, TicketViewer viewer) => viewer.role != Role.vendor || ticket['user_id'] == viewer.userId;

/// Someone is waiting for this person to write.
bool needsMyReply(Json ticket, TicketViewer viewer) {
  final status = ticket['status'];
  return isOwnTicket(ticket, viewer) ? status == 'waiting_user' : status == 'open' || status == 'reopened';
}

/// A status in this person's words: "waiting" is on them when they asked, and on the customer when a shop helps.
BadgeSpec ticketStatusFor(Object? status, bool own) {
  final badge = ticketBadge(status);
  if (status == 'waiting_user') return (label: own ? 'Waiting for you' : 'Waiting for the customer', tone: badge.tone);
  if (!own && (status == 'open' || status == 'reopened')) return (label: 'Needs your reply', tone: StatusTone.warning);
  if (status == 'reopened') return (label: 'Open again', tone: badge.tone);
  return badge;
}

/// A status change is kept as a message ("[status:resolved] note"). Null for a real message.
({String status, String note})? statusChangeOf(String message) {
  final match = RegExp(r'^\[status:([a-z_]+)\]\s*([\s\S]*)$').firstMatch(message);
  return match == null ? null : (status: match[1]!, note: match[2]!.trim());
}

const _changes = {
  'open': 'opened this',
  'in_progress': 'started working on this',
  'waiting_user': 'asked for a reply',
  'resolved': 'marked this as resolved',
  'closed': 'closed this',
  'reopened': 'opened this again',
};

/// "PrintBot support marked this as resolved".
String statusChangeSentence(String who, String status) => '$who ${_changes[status] ?? 'changed the status'}';

/// The latest message for a list, with a status change in words. (The API sends its first 160 characters.)
String? lastMessageLine(Json ticket) {
  final last = asString(ticket['last_message']);
  if (last == null) return null;
  final change = statusChangeOf(last);
  if (change == null) return last;
  return change.note.isNotEmpty ? change.note : 'Status: ${ticketBadge(change.status).label.toLowerCase()}';
}

/// Who wrote a message, as this person would say it.
({String name, bool mine}) senderOf(Json message, Json ticket, TicketViewer viewer) {
  final senderId = asString(message['sender_id']);
  final type = message['sender_type'];
  final mine = senderId != null && viewer.userId != null ? senderId == viewer.userId : type == (viewer.role == Role.vendor ? 'vendor' : 'user');
  if (mine) return (name: 'You', mine: true);
  if (type == 'admin' || type == 'system') return (name: 'PrintBot support', mine: false);
  final vendor = asString(ticket['vendor_name'])?.trim();
  if (type == 'vendor') return (name: vendor == null || vendor.isEmpty ? 'The shop' : vendor, mine: false);
  final customer = asString(ticket['customer_name'])?.trim();
  return (name: customer == null || customer.isEmpty ? 'Customer' : customer, mine: false);
}

/// Topic icon for a ticket's category (support.constants.ts). The status pill carries the colour.
IconData ticketCategoryIcon(Object? category) => switch ('${category ?? ''}') {
      'print_quality' => LucideIcons.printer,
      'refund' => LucideIcons.rotate_ccw,
      'payment_failed' => LucideIcons.credit_card,
      'otp_issue' => LucideIcons.key_round,
      'delay' => LucideIcons.clock,
      'wrong_item' => LucideIcons.package_x,
      'vendor_behavior' => LucideIcons.store,
      'account' => LucideIcons.user,
      _ => LucideIcons.message_circle,
    };

class SupportTopic {
  const SupportTopic(this.category, this.label, this.problems);
  final String category, label;
  final List<(String value, String label)> problems;
}

/// Plain-words topics mapped to the server's support categories and subcategories (support.constants.ts).
const customerTopics = [
  SupportTopic('print_quality', 'Print quality', [
    ('alignment_issue', 'Pages cut off or misaligned'),
    ('color_issue', 'Colours faded or wrong'),
    ('paper_issue', 'Wrong paper or size'),
    ('other', 'Something else'),
  ]),
  SupportTopic('refund', 'Refund', [
    ('refund_delay', "Refund hasn't arrived"),
    ('partial_refund', 'Only part was refunded'),
    ('other', 'Something else'),
  ]),
  SupportTopic('payment_failed', 'Payment', [
    ('duplicate_debit', 'Charged twice'),
    ('gateway_timeout', 'Payment failed but money left'),
    ('upi_issue', 'UPI problem'),
    ('other', 'Something else'),
  ]),
  SupportTopic('otp_issue', 'Pickup code', [
    ('otp_invalid', "The code didn't work"),
    ('otp_expired', 'The code expired'),
    ('otp_not_received', 'No code in the app'),
    ('other', 'Something else'),
  ]),
  SupportTopic('delay', 'Delay', [
    ('vendor_delay', 'Not ready on time'),
    ('pickup_delay', 'Kept waiting at pickup'),
    ('other', 'Something else'),
  ]),
  SupportTopic('wrong_item', 'Wrong order', [
    ('wrong_file_printed', 'Wrong file printed'),
    ('missing_pages', 'Pages missing'),
    ('incorrect_stationery', 'Wrong stationery'),
    ('other', 'Something else'),
  ]),
  SupportTopic('vendor_behavior', 'The shop', [
    ('service_refusal', 'Refused my order'),
    ('overcharge', 'Asked me to pay extra'),
    ('misconduct', 'Bad experience'),
    ('other', 'Something else'),
  ]),
  SupportTopic('account', 'My account', [
    ('login_issue', "Can't sign in"),
    ('2fa_issue', 'Two-step verification'),
    ('profile_issue', 'Profile details'),
    ('other', 'Something else'),
  ]),
  SupportTopic('other', 'Something else', [('other', 'Something else')]),
];

/// What a shop asks PrintBot about.
const shopTopics = [
  SupportTopic('billing', 'Payouts and fees', [
    ('unexpected_charge', "A fee I didn't expect"),
    ('invoice_mismatch', 'An invoice or payout looks wrong'),
    ('tax_issue', 'GST or tax'),
    ('other', 'Something else'),
  ]),
  SupportTopic('account', 'My shop', [
    ('profile_issue', 'Shop or bank details'),
    ('login_issue', "Can't sign in"),
    ('2fa_issue', 'Two-step verification'),
    ('other', 'Something else'),
  ]),
  SupportTopic('otp_issue', 'Pickup codes', [
    ('otp_invalid', "A customer's code didn't work"),
    ('other', 'Something else'),
  ]),
  SupportTopic('other', 'Something else', [('other', 'Something else')]),
];

/// The new conversation's payload: priority from the topic, a subject from the problem (and the order).
Json ticketPayload({required SupportTopic topic, required String problem, required String message, String? orderId, String? paymentId}) {
  final problemLabel = topic.problems.where((item) => item.$1 == problem).map((item) => item.$2).firstOrNull ?? topic.label;
  return {
    'category': topic.category,
    'subcategory': problem,
    'priority': topic.category == 'refund' || topic.category == 'payment_failed' ? 'high' : 'medium',
    'subject': orderId != null ? '$problemLabel — order ${orderRef(orderId)}' : problemLabel,
    'message': message.trim(),
    'order_id': ?orderId,
    if (orderId == null) 'payment_id': ?paymentId,
  };
}
