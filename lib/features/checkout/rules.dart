import 'dart:math' as math;

import '../../core/api/json.dart';
import '../../data/models.dart';
import 'catalog.dart';
import 'draft.dart';
import 'photo_shape.dart';
import '../../data/page_selection.dart';

/// expoPrintbotApp lib/checkout/rules.ts (and the bits of services.ts / vendorFormat.ts the checkout uses).

const maxNotesLength = 500;
const maxCopies = 999;

const serviceFallbackLabels = {
  'NORMAL_PRINT': 'Documents',
  'ARCHITECTURAL_DESIGN_PRINT': 'Large format',
  'HARD_BINDING': 'Hard binding',
  'PASSPORT_PHOTOS': 'Photos',
  'STATIONERY_ITEMS': 'Stationery',
  'LEGAL_DOCUMENTS': 'Legal documents',
};

/// Short plain name for a service ("NORMAL_PRINT" → "Documents"), "Print order" without one. Every area words services
/// with this (the design system's names win over a shop catalog's label).
String serviceLabel(Object? serviceType) {
  if (serviceType == null || '$serviceType'.isEmpty) return 'Print order';
  final known = serviceFallbackLabels['$serviceType'];
  if (known != null) return known;
  final words = '$serviceType'.replaceAll('_', ' ').toLowerCase();
  return words[0].toUpperCase() + words.substring(1);
}

CatalogService? findService(CheckoutCatalog? catalog, String? serviceType) {
  if (catalog == null || serviceType == null) return null;
  for (final service in catalog.services) {
    if (service.json['service_type'] == serviceType) return service;
  }
  return null;
}

String? serviceTypeOf(CatalogService service) => asString(service.json['service_type']);

bool isPhotoService(String? serviceType) => serviceType == 'PASSPORT_PHOTOS';
bool isStationeryService(String? serviceType) => serviceType == 'STATIONERY_ITEMS';

/// End-to-end encrypted legal documents: written in the app or uploaded as a PDF, always printed whole.
bool isLegalService(String? serviceType) => serviceType == 'LEGAL_DOCUMENTS';

/// Where an order for this service starts after the shop page: stationery → options, legal → the document step.
String firstCheckoutStep(String? serviceType) => switch (serviceType) {
      'STATIONERY_ITEMS' => '/checkout/options',
      'LEGAL_DOCUMENTS' => '/checkout/your-document',
      _ => '/checkout/files',
    };

bool serviceAccepts(CatalogService? service, DraftFileKind kind) {
  if (service == null) return false;
  final type = serviceTypeOf(service);
  if (type == 'STATIONERY_ITEMS') return false;
  if (type == 'PASSPORT_PHOTOS') return kind == DraftFileKind.image;
  return service.accepts.contains(kind.name);
}

/// Paper sizes the service allows that this vendor has priced, in the service's order.
List<PaperSizeOption> availablePaperSizes(CheckoutCatalog catalog, CatalogService service) {
  final allowed = serviceTypeOf(service) == 'HARD_BINDING' ? const ['A4'] : service.paperSizes;
  final byKey = {for (final size in catalog.paperSizes) size.key: size};
  return [for (final key in allowed) ?byKey[key]];
}

/// ARCHITECTURAL only allows spiral binding, and only on A3. HARD_BINDING uses covers instead.
List<BindingOption> availableBindings(CheckoutCatalog catalog, CatalogService service, String? pageSize) {
  final type = serviceTypeOf(service);
  if (!service.allowsBinding || type == 'HARD_BINDING') return const [];
  if (type == 'ARCHITECTURAL_DESIGN_PRINT') {
    return pageSize == 'A3' ? catalog.bindings.where((b) => b.key == 'spiral_binding').toList() : const [];
  }
  return catalog.bindings;
}

/// Legal documents: paper size, colour, sides and copies only (docs/sealed-documents.md).
bool showsPaperType(CheckoutCatalog catalog, CatalogService service) =>
    service.allowsPaperType && catalog.paperTypes.isNotEmpty && !isLegalService(serviceTypeOf(service));

/// Double-sided printing is offered for multi-page documents on regular paper sizes.
bool showsSides(String? serviceType, DraftFileKind kind) =>
    kind == DraftFileKind.document && (serviceType == 'NORMAL_PRINT' || serviceType == 'HARD_BINDING' || serviceType == 'LEGAL_DOCUMENTS');

/// Documents can print a page range, except legal documents (always printed whole).
bool showsPageSelection(DraftFileKind kind, [String? serviceType]) => kind == DraftFileKind.document && !isLegalService(serviceType);

T? _prefer<T>(List<T> items, String Function(T) key, String preferred) {
  for (final item in items) {
    if (key(item) == preferred) return item;
  }
  return items.isEmpty ? null : items.first;
}

PrintSettings defaultSettings(CheckoutCatalog catalog, CatalogService service, DraftFileKind kind) {
  final type = serviceTypeOf(service);
  if (type == 'PASSPORT_PHOTOS') {
    return PrintSettings(
      photoSize: _prefer(catalog.photoSizes, (s) => s.key, 'passport_photo')?.key,
      photoFinish: _prefer(catalog.photoFinishes, (f) => f.key, 'glossy')?.key,
      copies: 1,
    );
  }
  final paperSize = _prefer(availablePaperSizes(catalog, service), (s) => s.key, 'A4');
  return PrintSettings(
    pageSize: paperSize?.key,
    color: paperSize != null && paperSize.bwPrice == null && paperSize.colorPrice != null ? 'color' : 'bw',
    copies: 1,
    pageSelection: showsPageSelection(kind, type) ? 'all' : null,
    sides: showsSides(type, kind) ? 'single' : null,
    bindingType: service.allowsBinding && type != 'HARD_BINDING' ? 'none' : null,
    paperType: showsPaperType(catalog, service) ? _prefer(catalog.paperTypes, (t) => t.key, 'normal_paper')?.key : null,
    coverColor: type == 'HARD_BINDING' ? catalog.covers.firstOrNull?.key : null,
    goldenBorder: type == 'HARD_BINDING' ? false : null,
  );
}

/// Keeps only the settings that apply to this service/file and that the vendor still offers (e.g. drops spiral binding
/// when an architectural print is switched away from A3).
PrintSettings sanitizeSettings(CheckoutCatalog catalog, CatalogService service, DraftFileKind kind, PrintSettings settings) {
  final type = serviceTypeOf(service);
  final defaults = defaultSettings(catalog, service, kind);
  final copies = math.min(maxCopies, math.max(1, settings.copies ?? 1));
  final notes = (settings.notes?.trim().isNotEmpty ?? false) ? _cut(settings.notes!, maxNotesLength) : null;

  if (type == 'PASSPORT_PHOTOS') {
    final size = catalog.photoSizes.any((s) => s.key == settings.photoSize) ? settings.photoSize : defaults.photoSize;
    final finish = catalog.photoFinishes.any((f) => f.key == settings.photoFinish) ? settings.photoFinish : defaults.photoFinish;
    return PrintSettings(photoSize: size, photoFinish: finish, copies: copies, notes: notes);
  }

  final sizes = availablePaperSizes(catalog, service);
  final size = sizes.where((s) => s.key == settings.pageSize).firstOrNull ?? sizes.where((s) => s.key == defaults.pageSize).firstOrNull;
  bool colorAllowed(String color) => color == 'bw' ? size?.bwPrice != null : size?.colorPrice != null;
  final color = settings.color != null && colorAllowed(settings.color!) ? settings.color : defaults.color;

  // "Mixed" needs a server that prices it, and both colours at this size.
  final canMix = catalog.pageOverrides && showsPageSelection(kind, type);
  final mixedColor = canMix && size?.bwPrice != null && size?.colorPrice != null ? settings.mixedColor : null;
  final mixedSides = canMix && showsSides(type, kind) ? settings.mixedSides : null;

  String? pageSelection, sides, bindingType, paperType, coverColor;
  bool? goldenBorder;
  if (showsPageSelection(kind, type)) {
    pageSelection = settings.pageSelection != null && settings.pageSelection!.trim().isNotEmpty ? settings.pageSelection : 'all';
  }
  if (showsSides(type, kind)) sides = settings.sides == 'double' && mixedSides == null ? 'double' : 'single';
  if (service.allowsBinding && type != 'HARD_BINDING') {
    final bindings = availableBindings(catalog, service, size?.key);
    bindingType = bindings.any((b) => b.key == settings.bindingType) ? settings.bindingType : 'none';
  }
  if (showsPaperType(catalog, service)) {
    paperType = catalog.paperTypes.any((t) => t.key == settings.paperType) ? settings.paperType : defaults.paperType;
  }
  if (type == 'HARD_BINDING') {
    coverColor = catalog.covers.any((c) => c.key == settings.coverColor) ? settings.coverColor : defaults.coverColor;
    final cover = catalog.covers.where((c) => c.key == coverColor).firstOrNull;
    goldenBorder = (settings.goldenBorder ?? false) && cover?.goldenBorderPrice != null;
  }
  return PrintSettings(
    pageSize: size?.key,
    color: mixedColor != null ? 'bw' : color,
    copies: copies,
    pageSelection: pageSelection,
    sides: sides,
    bindingType: bindingType,
    paperType: paperType,
    coverColor: coverColor,
    goldenBorder: goldenBorder,
    notes: notes,
    mixedColor: mixedColor,
    mixedSides: mixedSides,
  );
}

String _cut(String text, int max) => text.length > max ? text.substring(0, max) : text;

/// The files another service of the same shop prints too, with its usual settings (copies and notes stay). Legal documents
/// are encrypted for that service only.
List<DraftFile> keptFor(CheckoutCatalog catalog, CatalogService service, List<DraftFile> files) => [
      if (!isLegalService(serviceTypeOf(service)))
        for (final file in files)
          if (file.sealed == null && serviceAccepts(service, file.kind))
            file.copyWith(settings: sanitizeSettings(catalog, service, file.kind, PrintSettings(copies: file.settings.copies, notes: file.settings.notes))),
    ];

/// Validation problem for a file that would make the server reject the checkout, if any.
String? fileProblem(DraftFile file) {
  if (file.status == UploadStatus.uploading) return 'Still uploading';
  if (file.status == UploadStatus.failed || file.uploaded == null) return file.error ?? 'Upload failed';
  if (file.kind == DraftFileKind.document) {
    final parsed = parsePageSelection(file.settings.pageSelection, file.uploaded!.pageCount);
    if (parsed is PagesError) return parsed.message;
    return mixedProblem(file, MixedOption.color) ?? mixedProblem(file, MixedOption.sides);
  }
  return null;
}

/// The two settings that can differ per page.
enum MixedOption {
  color('in colour', 'in black & white'),
  sides('on both sides', 'on one side');

  const MixedOption(this.words, this.otherWords);
  final String words, otherWords;

  String? pagesOf(PrintSettings settings) => this == color ? settings.mixedColor : settings.mixedSides;
}

/// The pages of a document that are printed; none while its page selection is unfinished.
List<int> printedPages(DraftFile file) => switch (parsePageSelection(file.settings.pageSelection, file.uploaded?.pageCount ?? 0)) {
      PagesOk(:final pages) => pages,
      PagesError() => const [],
    };

/// The mixed pages that are really printed: pages left out of the print since are skipped.
List<int> mixedPages(DraftFile file, MixedOption option) {
  final value = option.pagesOf(file.settings);
  if (value == null || value.trim().isEmpty) return const [];
  final printed = printedPages(file).toSet();
  return switch (parsePageSelection(value, file.uploaded?.pageCount ?? 0)) {
    PagesOk(:final pages) => pages.where(printed.contains).toList(),
    PagesError() => const [],
  };
}

/// What to fix in a "Mixed" choice; null when it's fine or not used.
String? mixedProblem(DraftFile file, MixedOption option) {
  final value = option.pagesOf(file.settings);
  if (value == null) return null;
  if (value.trim().isEmpty) return 'Choose the pages to print ${option.words}';
  final parsed = parsePageSelection(value, file.uploaded?.pageCount ?? 0);
  if (parsed is PagesError) return parsed.message;
  return mixedPages(file, option).isEmpty ? "These pages aren't printed. Choose the pages to print ${option.words}" : null;
}

/// `page_overrides` for the API: only the pages that differ from the file's own colour and sides.
List<Json> pageOverrides(DraftFile file) {
  final count = file.uploaded?.pageCount ?? 0;
  // "all" is a selection's word; an override names its pages.
  String text(List<int> pages) => pages.length == count ? '1-$count' : formatPageSelection(pages, count);
  final color = mixedPages(file, MixedOption.color), sides = mixedPages(file, MixedOption.sides);
  return [
    if (color.isNotEmpty) {'pages': text(color), 'color': 'color'},
    if (sides.isNotEmpty) {'pages': text(sides), 'sides': 'double'},
  ];
}

/// A file's settings as the API takes them.
Json payloadSettings(DraftFile file) {
  final json = file.settings.toJson()
    ..remove('mixed_color')
    ..remove('mixed_sides');
  if (file.isImage) {
    // Photo prints are cut to their size; any other service prints the whole picture.
    final size = file.settings.photoSize;
    final edit = file.edit.toPayload(file.pixels, photoAspect(size), cut: size != null);
    return edit == null ? json : {...json, 'photo_edit': edit};
  }
  final overrides = file.sealed == null ? pageOverrides(file) : const <Json>[];
  return overrides.isEmpty ? json : {...json, 'page_overrides': overrides};
}

/// The mixed pages of [settings] for another file: those it has. With none of them, that setting isn't mixed there.
PrintSettings fitMixedPages(PrintSettings settings, int pageCount) {
  String? fit(String? value) {
    if (value == null || pageCount < 2) return null;
    // Read without a limit: the pages past this file's end are dropped, not an error.
    final parsed = value.trim().isEmpty ? null : parsePageSelection(value, 1 << 20);
    if (parsed is! PagesOk) return null;
    final pages = parsed.pages.where((page) => page <= pageCount).toList();
    if (pages.isEmpty) return null;
    return pages.length == pageCount ? '1-$pageCount' : formatPageSelection(pages, pageCount);
  }

  return settings.copyWith(mixedColor: fit(settings.mixedColor), mixedSides: fit(settings.mixedSides));
}

/// Whether the quote priced every "Mixed" choice in [payload]. A server that doesn't know them ignores them, and the
/// order would be printed all in black & white, so nothing may be paid then.
bool quoteKeepsMixedPages(Json payload, Quote quote) {
  for (final file in asJsonList(payload['files'])) {
    final wanted = asJsonList(asJson(file['settings'])['page_overrides']);
    if (wanted.isEmpty) continue;
    final priced = quote.lines.where((line) => line.fileId == file['file_id']).firstOrNull?.settings ?? const <String, dynamic>{};
    final kept = asJsonList(priced['page_overrides']);
    for (final entry in wanted) {
      final key = entry['color'] != null ? 'color' : 'sides';
      // Every printed page is in it: the server makes it the file's own setting.
      if (!kept.any((k) => k[key] != null) && priced[key] != entry[key]) return false;
    }
  }
  return true;
}

const mixedPagesNotKept = "This shop can't print pages of one file differently right now. Choose one colour and one kind of sides for each file.";

/// The checkout payload shared by the quote and the payment. Null until it is complete: every file uploaded and valid,
/// and at least one file (or, for stationery orders, one item).
Json? buildCheckoutPayload({required String? serviceType, required List<DraftFile> files, required Map<String, int> stationery}) {
  if (serviceType == null) return null;
  final items = [
    for (final entry in stationery.entries)
      if (entry.value > 0) {'item_id': entry.key, 'quantity': entry.value},
  ];
  if (serviceType == 'STATIONERY_ITEMS') {
    return items.isNotEmpty ? {'service_type': serviceType, 'files': const <Json>[], 'stationery_items': items} : null;
  }
  if (files.isEmpty || files.any((file) => fileProblem(file) != null)) return null;
  return {
    'service_type': serviceType,
    'files': [
      for (final file in files) {'file_id': file.uploaded!.fileId, 'type': file.kind.name, 'settings': payloadSettings(file)},
    ],
    'stationery_items': items,
  };
}

String? _optionLabel<T>(List<T>? items, String Function(T) key, String Function(T) label, String? wanted) {
  if (wanted == null) return null;
  for (final item in items ?? <T>[]) {
    if (key(item) == wanted) return label(item);
  }
  return wanted.replaceAll('_', ' ');
}

/// Short human summary of a file's print settings, e.g. ["A4", "Black & white", "All 12 pages", "2 copies"].
List<String> describeSettings(DraftFile file, String? serviceType, CheckoutCatalog? catalog) {
  final s = file.settings;
  final parts = <String>[];
  final copies = s.copies ?? 1;
  if (serviceType == 'PASSPORT_PHOTOS') {
    final size = catalog?.photoSizes.where((o) => o.key == s.photoSize).firstOrNull;
    parts.add(size?.label ?? s.photoSize?.replaceAll('_', ' ') ?? 'Photo');
    final finish = _optionLabel<PhotoFinishOption>(catalog?.photoFinishes, (o) => o.key, (o) => o.label, s.photoFinish);
    if (finish != null) parts.add(finish);
    final inSets = (size?.photosPerCopy ?? 1) > 1;
    parts.add(inSets ? (copies == 1 ? '1 sheet' : '$copies sheets') : (copies == 1 ? '1 copy' : '$copies copies'));
    if (size != null) parts.add('${size.photosPerCopy * copies} ${size.photosPerCopy * copies == 1 ? 'photo' : 'photos'}');
  } else {
    if (s.pageSize != null) parts.add(s.pageSize!);
    final mixed = describePageOverrides(file.kind == DraftFileKind.document && file.uploaded != null ? pageOverrides(file) : null);
    parts.add(mixed.color ?? (s.color == 'color' ? 'Colour' : 'Black & white'));
    if (file.kind == DraftFileKind.document && file.uploaded != null) parts.add(describePageSelection(s.pageSelection, file.uploaded!.pageCount));
    parts.add(copies == 1 ? '1 copy' : '$copies copies');
    final sides = mixed.sides ?? (s.sides == 'double' ? 'Both sides' : null);
    if (sides != null) parts.add(sides);
    if (s.bindingType != null && s.bindingType != 'none') {
      parts.add(_optionLabel<BindingOption>(catalog?.bindings, (o) => o.key, (o) => o.label, s.bindingType) ?? s.bindingType!);
    }
    if (s.paperType != null && s.paperType != 'normal_paper') {
      parts.add(_optionLabel<PaperTypeOption>(catalog?.paperTypes, (o) => o.key, (o) => o.label, s.paperType) ?? s.paperType!);
    }
    if (serviceType == 'HARD_BINDING' && s.coverColor != null) {
      final cover = _optionLabel<CoverOption>(catalog?.covers, (o) => o.key, (o) => o.label, s.coverColor) ?? '${s.coverColor} cover';
      parts.add((s.goldenBorder ?? false) ? '$cover + golden border' : cover);
    }
  }
  if (s.notes != null && s.notes!.isNotEmpty) parts.add('Note added');
  return parts;
}

const _knownPhotoAspects = {
  'passport_photo': PhotoShape(35, 45, mm: (35, 45)),
  'stamp_photo': PhotoShape(20, 25, mm: (20, 25)),
  'visa_photo': PhotoShape(51, 51, mm: (51, 51)),
  'photo_4x6': PhotoShape(4, 6, landscape: true, mm: (101.6, 152.4)),
  'photo_5x7': PhotoShape(5, 7, landscape: true, mm: (127, 177.8)),
  'photo_a4': PhotoShape(210, 297, landscape: true, mm: (210, 297)),
};

/// The shape of a photo size, from its key or a "(35×45 mm)" label.
PhotoShape? photoAspect(String? photoSizeKey, [String? label]) {
  if (photoSizeKey != null && _knownPhotoAspects[photoSizeKey] != null) return _knownPhotoAspects[photoSizeKey];
  final match = label == null ? null : RegExp(r'(\d+(?:\.\d+)?)\s*[×x]\s*(\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(label);
  if (match == null) return null;
  final a = double.parse(match.group(1)!);
  final b = double.parse(match.group(2)!);
  if (a <= 0 || b <= 0) return null;
  // Given upright; decimals are scaled to whole numbers.
  final scale = a == a.roundToDouble() && b == b.roundToDouble() ? 1 : 10;
  return PhotoShape((math.min(a, b) * scale).round(), (math.max(a, b) * scale).round(), landscape: true);
}

/// The shape of one of the shop's photo sizes; null when it has none. The shop's own answer about the size in mm and
/// whether it lies down goes first (servers before 26 Dec 2026 don't send them).
PhotoShape? aspectOfSize(CheckoutCatalog catalog, String? sizeKey) {
  final size = catalog.photoSizes.where((s) => s.key == sizeKey).firstOrNull;
  final known = photoAspect(sizeKey, size?.label);
  final mm = size?.sizeMm;
  if (mm == null) return known;
  final landscape = size?.landscape ?? known?.landscape ?? false;
  return known != null
      ? PhotoShape(known.width, known.height, landscape: landscape, mm: mm)
      : PhotoShape((mm.$1 * 10).round(), (mm.$2 * 10).round(), landscape: landscape, mm: mm);
}

const softPhotoText = 'This photo is small for this size and may look blurry.';

/// Whether [file] prints below 150 DPI at its photo size, so it may look blurry. Only the part that prints counts.
bool photoLooksSoft(CheckoutCatalog catalog, String? serviceType, DraftFile file) {
  final pixels = file.pixels;
  final shape = file.isImage && isPhotoService(serviceType) ? aspectOfSize(catalog, file.settings.photoSize) : null;
  if (pixels == null || shape == null) return false;
  final cut = file.edit.cutFor(pixels, shape);
  return shape.looksSoft(cut.width, cut.height);
}

String formatBytes(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes < 1024 * 1024) return '${math.max(1, (bytes / 1024).round())} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

// ---- vendorFormat.ts ----

enum OpenTone { open, closed, closedNow }

/// `is_open` is the shop's own switch; `is_open_now` also checks its opening hours (IST).
OpenTone vendorOpenState(Object? isOpen, Object? isOpenNow) {
  final manualOpen = isOpen == null ? true : (asBool(isOpen) ?? false);
  final openNow = isOpenNow == null ? manualOpen : (asBool(isOpenNow) ?? false);
  if (openNow) return OpenTone.open;
  return manualOpen ? OpenTone.closedNow : OpenTone.closed;
}

/// What a customer must know before ordering from a closed shop. [opens]: "9:00 am", null when it's switched off.
({String title, String text}) closedShopNotice(String? opens) {
  const refund = "You get a full refund if it rejects the order, or if the order isn't ready within 24 hours of paying.";
  return opens != null
      ? (
          title: 'Closed now · Opens at $opens',
          text: 'You can still order and pay now. The shop checks your order in its first hour after opening, then prints it. $refund',
        )
      : (
          title: "Closed, and we don't know when it opens",
          text: 'You can still order and pay now. The shop checks your order once it opens again. $refund',
        );
}

/// "15 min" / "1.5 h" (callers add "about" or "ready in").
String? formatTurnaround(Object? minutes) {
  final value = asDouble(minutes);
  if (value == null || value <= 0) return null;
  if (value >= 90) {
    final hours = (value / 60 * 10).round() / 10;
    return '${hours == hours.roundToDouble() ? hours.toInt() : hours} h';
  }
  return '${value.round()} min';
}

/// `toBool`: booleans, "true"/"false", and 0/1 (or "0"/"1") from older endpoints.
bool toBool(Object? value) {
  if (value is bool) return value;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'true') return true;
    if (normalized == 'false' || normalized.isEmpty) return false;
    return (num.tryParse(normalized) ?? 0) != 0;
  }
  if (value is num) return value != 0;
  return false;
}

/// "09:00:00" → "9:00 AM" (vendorFormat.ts `formatShopTime`, a plain space before AM/PM).
String? formatShopTime(String? time) {
  if (time == null || time.isEmpty) return null;
  final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(time);
  if (match == null) return time;
  final hours = int.parse(match.group(1)!);
  final display = hours % 12 == 0 ? 12 : hours % 12;
  return '$display:${match.group(2)} ${hours >= 12 ? 'PM' : 'AM'}';
}

/// A shop that opens and closes at the same time is open all day ([isWithinShopHours]'s rule).
bool isAllDayHours(String? opening, String? closing) {
  final from = formatShopTime(opening);
  return from != null && from == formatShopTime(closing);
}

/// "9:00 am – 9:30 pm", "All day" ([isAllDayHours]), or null without hours.
String? formatShopHours(String? opening, String? closing) {
  final from = formatShopTime(opening), to = formatShopTime(closing);
  if (from == null || to == null) return null;
  return from == to ? 'All day' : '${from.toLowerCase()} – ${to.toLowerCase()}';
}

/// Whether it's within a shop's opening hours (India time) at [now]. No hours, or the same time twice, means all day;
/// closing before opening means overnight. The server has the same rule: outside them a customer can pay only knowing that.
bool isWithinShopHours(String? opening, String? closing, {DateTime? now}) {
  if (opening == null || closing == null || opening.isEmpty || closing.isEmpty || opening == closing) return true;
  final ist = (now ?? DateTime.now()).toUtc().add(const Duration(minutes: 330));
  final time = '${ist.hour.toString().padLeft(2, '0')}:${ist.minute.toString().padLeft(2, '0')}';
  final from = opening.substring(0, opening.length < 5 ? opening.length : 5);
  final to = closing.substring(0, closing.length < 5 ? closing.length : 5);
  return from.compareTo(to) < 0 ? time.compareTo(from) >= 0 && time.compareTo(to) <= 0 : time.compareTo(from) >= 0 || time.compareTo(to) <= 0;
}

/// Outside a shop's opening hours: the time it opens ("9:00 am"). Null inside them.
String? shopOpensAt(Json? shop, {DateTime? now}) {
  if (shop == null) return null;
  final opening = asString(shop['opening_time']), closing = asString(shop['closing_time']);
  if (isWithinShopHours(opening, closing, now: now)) return null;
  return formatShopTime(opening)?.toLowerCase();
}
