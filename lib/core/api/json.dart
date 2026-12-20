/// Lenient readers for API JSON: MariaDB decimals and counts often arrive as strings ("12.00", "3"), booleans as 0/1.
library;

typedef Json = Map<String, dynamic>;

double? asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

int? asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim()) ?? double.tryParse(value.trim())?.round();
  return null;
}

bool? asBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final v = value.trim().toLowerCase();
    if (v == 'true' || v == '1') return true;
    if (v == 'false' || v == '0') return false;
  }
  return null;
}

String? asString(Object? value) {
  if (value is String) return value.isEmpty ? null : value;
  if (value is num) return value.toString();
  return null;
}

DateTime? asDate(Object? value) => value is String ? DateTime.tryParse(value)?.toLocal() : null;

Json asJson(Object? value) => value is Map ? value.cast<String, dynamic>() : <String, dynamic>{};

List<Json> asJsonList(Object? value) => value is List ? value.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() : [];

/// `{ items, page, limit, total }`, or a bare list from older endpoints.
class PageOf<T> {
  const PageOf({required this.items, required this.page, required this.limit, required this.total});

  factory PageOf.fromJson(Object? data, T Function(Json) parse) {
    if (data is List) {
      final items = asJsonList(data).map(parse).toList();
      return PageOf(items: items, page: 1, limit: items.length, total: items.length);
    }
    final json = asJson(data);
    final items = asJsonList(json['items']).map(parse).toList();
    return PageOf(
      items: items,
      page: asInt(json['page']) ?? 1,
      limit: asInt(json['limit']) ?? items.length,
      total: asInt(json['total']) ?? items.length,
    );
  }

  final List<T> items;
  final int page, limit, total;

  bool get hasMore => page * limit < total;
}
