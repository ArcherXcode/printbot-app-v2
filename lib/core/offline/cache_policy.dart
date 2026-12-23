import 'package:flutter/foundation.dart';

import '../auth/jwt.dart';

/// What the offline copy may hold (docs/offline.md): a fixed list of kinds, each for customers or shops (admins get
/// none), each kept at most [CacheKind.maxAge] and [CacheKind.maxEntries] deep. Everything written goes through
/// [scrubForCache] first, which drops what must never be stored on the phone.
enum CacheKind {
  /// `GET /users/me` (the shop's profile, without bank or tax details, for shops).
  profile(_both, maxEntries: 1),

  /// `GET /orders/history`, one entry per list on screen (unsearched only).
  orderList(_customers, maxEntries: 20),

  /// `GET /orders/:id` as the customer sees it, without the pickup code (that is [pickupCode]).
  order(_customers, maxEntries: 100),

  /// A ready order's pickup code and its expiry, kept apart so it can go as soon as the order is collected or refunded.
  pickupCode(_customers, maxEntries: 20),

  /// `GET /notifications/history`.
  notifications(_both, maxEntries: 3),

  /// `GET /support/tickets` (the list only).
  supportTickets(_both, maxEntries: 1),

  /// The first page of shops near the customer (one per service filter).
  shopList(_customers, maxEntries: 8),

  /// `GET /vendors/:id` and `GET /vendors/:id/catalog`: shops the customer opened.
  shop(_customers, maxEntries: 40),
  shopCatalog(_customers, maxEntries: 40),

  /// `GET /chat/config` and the active chat with its latest messages.
  chatConfig(_both, maxEntries: 1),
  chat(_both, maxEntries: 1),

  /// The shop's open orders (the board) and the orders it opened.
  vendorBoard(_shops, maxEntries: 1),
  vendorOrder(_shops, maxEntries: 200),

  /// Earnings: `GET /vendor/dashboard`, `/vendor/payouts/summary`, `/vendor/payments` (no bank details anywhere).
  vendorDashboard(_shops, maxEntries: 1),
  vendorPayoutSummary(_shops, maxEntries: 1),
  vendorPayments(_shops, maxEntries: 1),

  /// `GET /vendor/settlements`, the first page of payouts.
  vendorPayouts(_shops, maxEntries: 1),

  /// The shop's settings as shown: services and stationery.
  vendorServices(_shops, maxEntries: 1),
  vendorStationery(_shops, maxEntries: 1);

  const CacheKind(this.roles, {required this.maxEntries});

  final Set<Role> roles;
  final int maxEntries;

  /// Older entries are pruned (on every open, and when written).
  Duration get maxAge => cacheMaxAge;

  bool allows(Role? role) => role != null && roles.contains(role);
}

const _customers = {Role.user};
const _shops = {Role.vendor};
const _both = {Role.user, Role.vendor};

/// How long anything stays in the offline copy without being refreshed.
const cacheMaxAge = Duration(days: 30);

/// Admins see everything on the platform: nothing of theirs is stored on the phone.
bool cachesFor(Role? role) => role == Role.user || role == Role.vendor;

/// One entry: a kind and the key inside it (an order id, a list's query, `me`).
@immutable
class CacheSlot {
  const CacheSlot(this.kind, [this.key = '']);
  final CacheKind kind;
  final String key;

  String get id => '${kind.name}:$key';

  @override
  bool operator ==(Object other) => other is CacheSlot && other.kind == kind && other.key == key;

  @override
  int get hashCode => Object.hash(kind, key);

  @override
  String toString() => 'CacheSlot($id)';
}

/// Field names that are never written, at any depth: credentials and tokens, payment secrets, bank and tax (KYC)
/// details, legal-document cryptography, and links to files (file contents are never fetched into the store at all).
const _neverExact = {
  'password', 'passcode', 'otp', 'otp_hash', 'otp_expiry', 'otp_locked', 'pickup_otp', 'token', 'access_token',
  'refresh_token', 'id_token', 'secret', 'signature', 'nonce', 'ciphertext', 'keys', 'key_material', 'content',
  'file_content', 'base64', 'bytes', 'pan', 'pan_number', 'gstin', 'aadhaar', 'aadhaar_number', 'upi', 'upi_id', 'vpa',
  'card', 'idempotency_key', 'device_token', 'push_token', 'recovery_codes', 'totp_secret',
};

final _neverPatterns = [
  RegExp(r'(^|_)urls?$'), // file_url, preview_url, photo_url, profile_image_url, url
  RegExp(r'password|secret|token|signature|passkey|credential'),
  RegExp(r'bank|ifsc|account_number|account_holder|beneficiary|kyc|aadhaar|gstin|pan_number'),
  RegExp(r'^razorpay_'),
  RegExp(r'(^|_)otp(_|$)'),
  RegExp(r'(private|public|wrapped|session|sealed|sign|content|device)_?key$'),
  RegExp(r'^card(_|$)'),
];

/// A string longer than this is not a field anyone reads offline (file contents, encoded blobs): it is dropped.
const _maxStringLength = 16 * 1024;

/// Whether a field called [name] may be stored.
bool storableField(String name) {
  final key = name.toLowerCase();
  if (_neverExact.contains(key)) return false;
  return !_neverPatterns.any((pattern) => pattern.hasMatch(key));
}

/// [value] without anything that must never be stored (see [storableField]), as plain JSON (maps, lists, strings,
/// numbers, booleans, null). Anything else is dropped.
Object? scrubForCache(Object? value) {
  if (value == null || value is bool || value is num) return value;
  if (value is String) return value.length > _maxStringLength ? null : value;
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (entry.key is String && storableField(entry.key as String)) entry.key as String: scrubForCache(entry.value),
    };
  }
  if (value is Iterable) return [for (final item in value) scrubForCache(item)];
  return null;
}
