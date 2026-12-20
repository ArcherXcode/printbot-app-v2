/// The shop's stationery items (expoPrintbotApp lib/catalog/stationery.ts).
library;

import '../../../core/api/json.dart';
import 'pricing.dart';
import 'vendor_format.dart';

/// Categories in the order shops see them (the API's `StationeryCategory`).
const stationeryCategories = [('FILE', 'Files'), ('PEN', 'Pens'), ('COPY', 'Copies'), ('REGISTER', 'Registers'), ('OTHER', 'Other')];

String categoryLabel(Object? category) => stationeryCategories.firstWhere((entry) => entry.$1 == category, orElse: () => ('OTHER', 'Other')).$2;

/// The web dashboard's limit for one item's stock.
const maxStock = 9999;
const maxStationeryName = 120;

/// An item with its numbers as numbers (older endpoints send strings and 0/1).
class StationeryRow {
  const StationeryRow({required this.id, required this.name, required this.category, required this.price, required this.stock, required this.active, this.photoUrl});

  factory StationeryRow.fromJson(Json item) {
    final category = '${item['category'] ?? ''}';
    return StationeryRow(
      id: '${item['id']}',
      name: '${item['name'] ?? ''}',
      category: stationeryCategories.any((entry) => entry.$1 == category) ? category : 'OTHER',
      price: toFiniteNumber(item['unit_price']) ?? 0,
      stock: (toFiniteNumber(item['stock_qty']) ?? 0).floor().clamp(0, 1 << 31),
      active: toBool(item['is_active']),
      photoUrl: asString(item['photo_url']),
    );
  }

  final String id, name, category;
  final double price;
  final int stock;
  final bool active;
  final String? photoUrl;
}

/// Why a typed stationery price can't be saved, or null. Stationery can't be free.
String? stationeryPriceError(String text) {
  final read = readPrice(text, 'Enter a price.');
  if (read.value == null) return read.error;
  return read.value! <= 0 ? 'Enter a price above ₹0.' : null;
}

/// A typed stock count, or null when it isn't a whole number from 0 to 9,999.
int? readStock(String text) {
  final clean = text.replaceAll(RegExp(r'[,\s]'), '');
  if (!RegExp(r'^\d{1,4}$').hasMatch(clean)) return null;
  final value = int.parse(clean);
  return value <= maxStock ? value : null;
}
