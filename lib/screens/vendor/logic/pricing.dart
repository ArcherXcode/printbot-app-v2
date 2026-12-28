/// Draft model of the shop's price list (GET /vendor/catalog/templates → PUT /vendor/catalog/templates/:group), ported
/// from expoPrintbotApp lib/catalog/pricing.ts: the same rules as the web dashboard and the API (0 to 1,00,000 with at
/// most two decimals).
library;

import '../../../core/api/json.dart';
import 'vendor_format.dart';

enum PriceField {
  base('base'),
  bw('bw'),
  color('color'),
  goldenBorder('golden_border');

  const PriceField(this.api);
  final String api;
}

/// Plain column names (never "B/W").
const priceLabels = {PriceField.base: 'Price', PriceField.bw: 'Black & white', PriceField.color: 'Colour', PriceField.goldenBorder: 'Golden border'};

/// The highest price the API takes for one option or item.
const maxPrice = 100000;

/// Suffixes the API uses to split a key into its prices; a new item's key must not end with one.
final _reservedSuffix = RegExp(r'(_bw|_color|_golden_border)$');

int _uidCounter = 0;
String _nextUid() => 'price-item-${++_uidCounter}';

class DraftItem {
  const DraftItem({required this.uid, required this.key, required this.label, required this.prices, this.photosPerCopy, required this.isNew});

  /// Stable local id for keys and error keys.
  final String uid;

  /// Saved option key; empty for items added on this screen (made from the name when saving).
  final String key;
  final String label;

  /// What the shop typed, per price.
  final Map<PriceField, String> prices;

  /// Photo sizes (`image` group) only.
  final String? photosPerCopy;
  final bool isNew;

  DraftItem withPrice(PriceField field, String value) =>
      DraftItem(uid: uid, key: key, label: label, prices: {...prices, field: value}, photosPerCopy: photosPerCopy, isNew: isNew);
}

/// "Glossy 130 GSM" → "glossy_130_gsm" (the key an added item is saved under).
String optionKeyFromLabel(String label) {
  final key = label.trim().toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  return key.length > 64 ? key.substring(0, 64) : key;
}

/// The name customers see for an item a shop added ("glossy_130_gsm" → "Glossy 130 Gsm").
String customerLabel(String key) => key.split('_').map((word) => word.isEmpty ? word : word[0].toUpperCase() + word.substring(1)).join(' ');

/// A group's config (`has_color_split`, `has_golden_border`).
Json _config(Json group) => asJson(group['config']);

List<PriceField> priceFieldsFor(Json group) {
  if (asBool(_config(group)['has_color_split']) == true) return const [PriceField.bw, PriceField.color];
  if (asBool(_config(group)['has_golden_border']) == true) return const [PriceField.base, PriceField.goldenBorder];
  return const [PriceField.base];
}

/// A saved price as the shop would type it: "2", "1.10".
String _priceText(Object? value) {
  final amount = toFiniteNumber(value) ?? 0;
  return amount == amount.roundToDouble() ? '${amount.round()}' : amount.toStringAsFixed(2);
}

/// A typed price: its value, or why it can't be used.
typedef PriceRead = ({double? value, String? error});

/// Reads a typed price in rupees: "2", "1.10", "₹ 12", "1,00,000". A comma before the last one or two digits ("1,5") is
/// a decimal point: some phone keyboards type one (a thousands comma always has three digits after it).
PriceRead readPrice(String? raw, [String emptyMessage = 'Enter a price, or 0.']) {
  var text = (raw ?? '').replaceAll(RegExp(r'[₹\s]'), '');
  if (text.isEmpty) return (value: null, error: emptyMessage);
  if (text.contains('-')) return (value: null, error: 'Enter 0 or more.');
  if (!text.contains('.') && RegExp(r',\d{1,2}$').hasMatch(text)) text = text.replaceFirstMapped(RegExp(r',(\d{1,2})$'), (m) => '.${m.group(1)}');
  text = text.replaceAll(',', '');
  if (!RegExp(r'^\d*\.?\d*$').hasMatch(text) || text == '.') return (value: null, error: 'Enter a price like 2 or 1.10.');
  final parts = text.split('.');
  if (parts.length > 1 && parts[1].length > 2) return (value: null, error: 'Use at most 2 decimals.');
  final value = double.tryParse(text.startsWith('.') ? '0$text' : (text.endsWith('.') ? '${text}0' : text));
  if (value == null || !value.isFinite) return (value: null, error: 'Enter a price like 2 or 1.10.');
  if (value > maxPrice) return (value: null, error: 'At most ${formatPrice(maxPrice)}.');
  return (value: value, error: null);
}

/// Number from a draft price, or null when it isn't a valid price yet.
double? draftPrice(String? raw) => readPrice(raw).value;

DraftItem toDraft(Json group, Json item) {
  final prices = asJson(item['prices']);
  final metadataPhotos = asJson(item['metadata'])['photos_per_copy'];
  final photos = asInt(item['photos_per_copy']) ?? (metadataPhotos is num ? metadataPhotos : null);
  return DraftItem(
    uid: _nextUid(),
    key: '${item['key'] ?? ''}',
    label: '${item['label'] ?? ''}',
    prices: {for (final field in priceFieldsFor(group)) field: _priceText(prices[field.api])},
    photosPerCopy: group['group'] == 'image' ? '${photos ?? 1}' : null,
    isNew: false,
  );
}

/// An item the shop adds on this screen, with the name and prices it typed.
DraftItem newDraftItem(Json group, String label, Map<PriceField, String> prices) => DraftItem(
      uid: _nextUid(),
      key: '',
      label: label.trim(),
      prices: prices,
      photosPerCopy: group['group'] == 'image' ? '1' : null,
      isNew: true,
    );

bool _samePrice(String? a, String? b) {
  final left = draftPrice(a);
  final right = draftPrice(b);
  return left != null && right != null ? left == right : (a ?? '').trim() == (b ?? '').trim();
}

/// True when one price differs from the saved one (compared as numbers: "2" and "2.00" are the same).
bool isPriceChanged(DraftItem? saved, DraftItem item, PriceField field) => saved == null || item.isNew || !_samePrice(saved.prices[field], item.prices[field]);

/// True when the draft differs from what's saved.
bool isDraftDirty(Json group, List<DraftItem> saved, List<DraftItem>? draft) {
  if (draft == null) return false;
  if (saved.length != draft.length) return true;
  final fields = priceFieldsFor(group);
  for (var index = 0; index < draft.length; index++) {
    final item = draft[index];
    final original = saved[index];
    if (item.isNew || original.key != item.key) return true;
    if ((item.photosPerCopy ?? '') != (original.photosPerCopy ?? '')) return true;
    if (fields.any((field) => !_samePrice(original.prices[field], item.prices[field]))) return true;
  }
  return false;
}

/// Why a new item's name can't be used, or null. [taken]: the keys already in the group.
String? newItemNameError(String label, Iterable<String> taken) {
  final key = optionKeyFromLabel(label);
  if (label.trim().length < 2) return 'Enter a name (at least 2 characters).';
  if (key.isEmpty) return 'Use letters or numbers in the name.';
  if (_reservedSuffix.hasMatch(key)) return "The name can't end with “bw”, “color” or “golden border”.";
  for (final existing in taken) {
    if (existing.toLowerCase() == key) return 'You already have one with this name.';
  }
  return null;
}

class ValidationResult {
  const ValidationResult(this.errors, this.payload);

  /// `uid:field` (or `uid:label`, `uid:photos`) → message.
  final Map<String, String> errors;

  /// What `PUT /vendor/catalog/templates/:group` takes.
  final List<Json> payload;
}

/// Checks a group and builds what the API takes: names for new items, unique keys, prices 0 to 1,00,000 with 2 decimals.
ValidationResult validateGroup(Json group, List<DraftItem> draft) {
  final errors = <String, String>{};
  final payload = <Json>[];
  final seenKeys = <String>{};
  final fields = priceFieldsFor(group);
  final groupKey = '${group['group']}';

  for (final item in draft) {
    final key = item.isNew ? optionKeyFromLabel(item.label) : item.key;
    final nameError = item.isNew ? newItemNameError(item.label, seenKeys) : (seenKeys.contains(key.toLowerCase()) ? 'This item is listed twice.' : null);
    if (nameError != null) errors['${item.uid}:label'] = nameError;
    seenKeys.add(key.toLowerCase());

    Json? metadata;
    if (groupKey == 'image') {
      final photos = num.tryParse(item.photosPerCopy ?? '');
      if (photos == null || photos != photos.roundToDouble() || photos < 1 || photos > 100) {
        errors['${item.uid}:photos'] = 'Use a whole number from 1 to 100.';
      } else {
        metadata = {'photos_per_copy': photos.toInt(), 'label': item.label.trim()};
      }
    }

    for (final field in fields) {
      final read = readPrice(item.prices[field]);
      if (read.value == null) {
        errors['${item.uid}:${field.api}'] = read.error!;
        continue;
      }
      final value = read.value!;
      payload.add({
        'option_group': groupKey,
        'option_key': field == PriceField.base ? key : '${key}_${field.api}',
        'unit_price': value == value.roundToDouble() ? value.round() : value,
        if (metadata != null && field == PriceField.base) 'metadata': metadata,
      });
    }
  }
  return ValidationResult(errors, payload);
}

/// Keys of PrintBot's built-in items per group; anything else in a shop's list was added by the shop.
Map<String, Set<String>>? builtInKeys(List<Json>? templates) {
  if (templates == null) return null;
  return {for (final group in templates) '${group['group']}': {for (final item in asJsonList(group['items'])) '${item['key']}'}};
}

class GroupCopy {
  const GroupCopy({required this.title, required this.footer, required this.noun, required this.canAdd, required this.placeholder});
  final String title;
  final String? footer;

  /// "binding" → "Add a binding".
  final String noun;

  /// Whether a shop can add its own items here: customers only ever see the built-in paper and photo sizes.
  final bool canAdd;
  final String placeholder;
}

/// Plain titles and notes for the API's groups.
GroupCopy groupCopy(Json group) => switch ('${group['group']}') {
      'paper_size' => const GroupCopy(title: 'Paper sizes', footer: "Price per printed page, per side. Set both to 0 for a size you don't print.", noun: 'paper size', canAdd: false, placeholder: ''),
      doubleSidedGroup => const GroupCopy(
          title: 'Both sides',
          footer: 'Price per sheet printed on both sides (two pages). Leave it at 0 to charge the two pages at their usual price.',
          noun: 'size',
          canAdd: false,
          placeholder: '',
        ),
      'paper_type' => const GroupCopy(
          title: 'Paper quality',
          footer: 'Extra per printed page, on top of the paper size price. Keep Standard at 0. Other papers show to customers once they have a price.',
          noun: 'paper',
          canAdd: true,
          placeholder: 'e.g. Glossy 130 GSM',
        ),
      'binding' => const GroupCopy(title: 'Binding', footer: 'Price per bound copy. Customers see the ones with a price.', noun: 'binding', canAdd: true, placeholder: 'e.g. Comb binding'),
      'hard_binding_file' => const GroupCopy(
          title: 'Hard binding covers',
          footer: "Price per bound copy. The golden border is an extra on top: leave it at 0 if you don't offer it. Customers see the covers with a price.",
          noun: 'cover',
          canAdd: true,
          placeholder: 'e.g. Green file',
        ),
      'image' => const GroupCopy(title: 'Photo sizes', footer: 'Price per sheet, with the number of photos shown. Customers order full sheets and see the sizes with a price.', noun: 'photo size', canAdd: false, placeholder: ''),
      'photo_finish' => const GroupCopy(title: 'Photo finish', footer: "Extra per photo copy. 0 means it's included.", noun: 'finish', canAdd: true, placeholder: 'e.g. Lustre'),
      _ => GroupCopy(title: '${group['label'] ?? ''}', footer: asString(group['description']), noun: 'item', canAdd: true, placeholder: 'Name'),
    };

/// Sheets printed on both sides: one price per sheet, for the sizes of `paper_size`.
const doubleSidedGroup = 'double_sided';

/// A two-sided sheet dearer than its two pages is never charged (the server keeps the lower price), so it's a mistake.
Map<String, String> doubleSidedErrors(List<DraftItem> doubleSided, List<DraftItem> paper) {
  final errors = <String, String>{};
  for (final item in doubleSided) {
    final size = paper.where((entry) => entry.key.toLowerCase() == item.key.toLowerCase()).firstOrNull;
    for (final field in const [PriceField.bw, PriceField.color]) {
      final sheet = draftPrice(item.prices[field]) ?? 0;
      if (sheet <= 0) continue;
      final page = draftPrice(size?.prices[field]) ?? 0;
      if (page <= 0) {
        errors['${item.uid}:${field.api}'] = "Set this size's price per page first.";
      } else if (sheet > page * 2) {
        errors['${item.uid}:${field.api}'] = 'Two pages cost ${formatPrice(page * 2)}. Use that or less.';
      }
    }
  }
  return errors;
}

/// "2 black & white A4 pages: ₹4 on two sheets, ₹3 on both sides of one." Null until a two-sided price is set.
String? doubleSidedPreview(List<DraftItem> items, List<DraftItem> paper) {
  bool priced(DraftItem item) => (draftPrice(item.prices[PriceField.bw]) ?? 0) > 0;
  final item = items.where((entry) => entry.key == 'A4' && priced(entry)).firstOrNull ?? items.where(priced).firstOrNull;
  if (item == null) return null;
  final page = draftPrice(paper.where((entry) => entry.key == item.key).firstOrNull?.prices[PriceField.bw]) ?? 0;
  if (page <= 0) return null;
  return '2 black & white ${item.label.isNotEmpty ? item.label : item.key} pages: ${formatPrice(page * 2)} on two sheets, ${formatPrice(draftPrice(item.prices[PriceField.bw])!)} on both sides of one.';
}

/// "10 black & white A4 pages: ₹20 (₹100 in colour). You receive ₹18.61." — what customers pay and, once the fees have
/// loaded, what the shop receives for it on its payout cycle.
String? paperSizePreview(List<DraftItem> items, double Function(double price)? receive) {
  if (items.isEmpty) return null;
  final a4 = items.where((item) => item.key.toUpperCase() == 'A4' || item.label.trim().toUpperCase() == 'A4').firstOrNull ?? items.first;
  final bw = draftPrice(a4.prices[PriceField.bw]);
  final colour = draftPrice(a4.prices[PriceField.color]);
  if (bw == null || bw <= 0) return null;
  final size = a4.label.isNotEmpty ? a4.label : a4.key;
  final earning = receive != null ? ' You receive ${formatPrice(receive(bw * 10))}.' : '';
  return '10 black & white $size pages: ${formatPrice(bw * 10)}${colour != null && colour != 0 ? ' (${formatPrice(colour * 10)} in colour)' : ''}.$earning';
}
