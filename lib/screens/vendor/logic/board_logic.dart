/// The shop board's rules (expoPrintbotApp components/vendor/vendorActions.ts and VendorBoard.tsx): one next action
/// per status, which orders can be rejected, the four columns sorted by deadline, and a row's wording.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/api/json.dart';
import '../../../data/status.dart';
import 'vendor_format.dart';
import '../labels/label.dart' show spacedCode;

enum VendorAction { accept, start, ready, verify }

/// `short` is the compact list-row label; `label` the full one (ticket bottom bar, accessibility).
class ActionSpec {
  const ActionSpec(this.action, this.label, this.short, this.icon);
  final VendorAction action;
  final String label, short;
  final IconData icon;
}

/// Exactly one primary action per order.
ActionSpec? nextAction(Object? status) => switch (normalizeStatus(status)) {
      'PAID' => const ActionSpec(VendorAction.accept, 'Accept order', 'Accept', LucideIcons.check),
      'ACCEPTED' => const ActionSpec(VendorAction.start, 'Start printing', 'Start', LucideIcons.printer),
      'PRINTING' => const ActionSpec(VendorAction.ready, 'Mark as ready', 'Ready', LucideIcons.package_check),
      'READY' => const ActionSpec(VendorAction.verify, 'Verify pickup code', 'Verify', LucideIcons.key_round),
      _ => null,
    };

bool canReject(Object? status) {
  final value = normalizeStatus(status);
  return value == 'PAID' || value == 'ACCEPTED';
}

/// What closing the shop does (the Open/Closed switch).
const shopClosedNote = "Customers see that you're closed. They can still order, and you check those orders when you open.";

const boardColumns = [('PAID', 'New'), ('ACCEPTED', 'Accepted'), ('PRINTING', 'Printing'), ('READY', 'Ready')];

String columnLabel(String column) => boardColumns.firstWhere((c) => c.$1 == column, orElse: () => (column, column)).$2;

const boardEmptyText = {
  'PAID': 'No new orders.',
  'ACCEPTED': 'No accepted orders.',
  'PRINTING': 'Nothing printing.',
  'READY': 'No orders waiting for pickup.',
};

/// Open orders by column, most urgent (closest deadline) first. Orders in other statuses are left out.
Map<String, List<Json>> groupByColumn(List<Json> orders) {
  final groups = {for (final column in boardColumns) column.$1: <Json>[]};
  for (final order in orders) {
    groups[normalizeStatus(order['status'])]?.add(order);
  }
  const far = 8640000000000000;
  for (final list in groups.values) {
    list.sort((a, b) => (orderDeadline(a)?.millisecondsSinceEpoch ?? far).compareTo(orderDeadline(b)?.millisecondsSinceEpoch ?? far));
  }
  return groups;
}

/// Ids among [paid] the board hasn't seen before (null [known]: the first load, nothing is new).
List<Json> freshOrders(Set<String>? known, List<Json> paid) =>
    known == null ? const [] : paid.where((order) => !known.contains('${order['id']}')).toList();

/// "2 files · 14 pages · ₹40" / "4 photos · ₹120".
String boardRowWhat(Json order) {
  final files = toFiniteNumber(order['item_count'])?.round() ?? 0;
  final pages = toFiniteNumber(order['total_pages'] ?? order['page_count'])?.round();
  final photos = order['service_type'] == 'PASSPORT_PHOTOS';
  return [
    photos ? pluralize(files == 0 ? 1 : files, 'photo') : (files > 0 ? pluralize(files, 'file') : null),
    !photos && pages != null && pages != 0 ? pluralize(pages, 'page') : null,
    formatPrice(order['total_price']),
  ].whereType<String>().join(' · ');
}

/// What the row says about time: its pickup code (READY), to tell the packages apart, past the deadline, or the time left.
({String text, DeadlineTone tone}) boardRowTime(Json order, DateTime now) {
  // The 24 h deadline is "ready by"; once READY it is met, so the row stops counting down.
  final deadline = normalizeStatus(order['status']) == 'READY' ? null : orderDeadline(order);
  if (deadline == null) {
    final code = asString(order['pickup_otp']);
    return (text: code == null ? 'Waiting for pickup' : 'Code ${spacedCode(code)}', tone: DeadlineTone.neutral);
  }
  final left = deadline.difference(now);
  final text = left <= Duration.zero ? 'Past the 24 h deadline' : '${formatDuration(left)} left';
  return (text: text, tone: deadlineTone(left));
}
