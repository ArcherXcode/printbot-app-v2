/// An ordered item's settings in plain words, the same for the customer, the shop and admin (expoPrintbotApp
/// lib/orders/status.ts `describeItemSettings`).
library;

import '../core/api/json.dart';
import 'page_selection.dart';

/// "photo_size_4x6" → "Photo Size 4x6".
String? humanizeKey(Object? key) {
  if (key is! String || key.isEmpty) return null;
  return key.replaceAll('_', ' ').replaceAllMapped(RegExp(r'\b\w'), (m) => m[0]!.toUpperCase());
}

/// "2 sheets of 6" for passport, stamp and visa photos, which are sold by the full sheet; null for anything else.
String? sheetsText(int copies, Json settings) {
  final perSheet = asInt(settings['photos_per_copy']) ?? 1;
  return perSheet > 1 ? '${copies == 1 ? '1 sheet' : '$copies sheets'} of $perSheet' : null;
}

/// Every setting of an ordered item ("A4", "Colour", "All 12 pages", "Both sides", "2 copies").
List<String> describeItemSettings(Object? rawSettings, Object? pageCount, bool isDocument) {
  if (rawSettings is! Map) return const [];
  final settings = asJson(rawSettings);
  final parts = <String>[];
  final copies = asInt(settings['copies']) ?? 1;
  if (asString(settings['photo_size']) != null) {
    parts.add(humanizeKey(settings['photo_size']) ?? '');
    if (asString(settings['photo_finish']) != null) parts.add(humanizeKey(settings['photo_finish']) ?? '');
  } else {
    final size = asString(settings['page_size']);
    if (size != null) parts.add(size);
    final mixed = isDocument ? describePageOverrides(settings['page_overrides']) : (color: null, sides: null);
    parts.add(mixed.color ?? (settings['color'] == 'color' ? 'Colour' : 'Black & white'));
    if (isDocument) parts.add(describePageSelection(asString(settings['page_selection']), asInt(pageCount)));
    final sides = mixed.sides ?? (settings['sides'] == 'double' ? 'Both sides' : null);
    if (sides != null) parts.add(sides);
    final binding = asString(settings['binding_type']);
    if (binding != null && binding != 'none') parts.add(humanizeKey(binding) ?? '');
    final paper = asString(settings['paper_type']);
    if (paper != null && paper != 'normal_paper') parts.add(humanizeKey(paper) ?? '');
    final cover = asString(settings['cover_color']);
    if (cover != null) parts.add('${humanizeKey(cover)} cover${asBool(settings['golden_border']) == true ? ' + golden border' : ''}');
  }
  parts.add(sheetsText(copies, settings) ?? (copies == 1 ? '1 copy' : '$copies copies'));
  return parts.where((part) => part.isNotEmpty).toList();
}
