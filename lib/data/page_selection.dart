/// Page ranges like "1-3,5" (expoPrintbotApp lib/checkout/pageSelection.ts, same messages): the API takes
/// `page_selection` as "all" or such a list. Checkout checks them as they're typed; every role's order screens describe
/// them ("Pages 1–3, 5 · 4 of 12 pages").
sealed class PageSelectionResult {
  const PageSelectionResult();
}

class PagesOk extends PageSelectionResult {
  const PagesOk(this.pages);
  final List<int> pages;
}

class PagesError extends PageSelectionResult {
  const PagesError(this.message);
  final String message;
}

PageSelectionResult parsePageSelection(String? selection, int pageCount) {
  final raw = (selection ?? 'all').trim().toLowerCase();
  if (raw.isEmpty || raw == 'all') return PagesOk([for (var i = 1; i <= pageCount; i++) i]);
  if (!RegExp(r'^[0-9,\-\s]+$').hasMatch(raw)) return const PagesError('Use only numbers, commas and ranges like 1-3');

  final pages = <int>{};
  for (final token in raw.split(',').map((part) => part.trim()).where((part) => part.isNotEmpty)) {
    final bounds = token.split('-').map((part) => part.trim()).toList();
    if (bounds.length > 2) return PagesError('Invalid page range "$token"');
    final start = int.tryParse(bounds[0]);
    final end = bounds.length == 1 ? start : int.tryParse(bounds[1]);
    if (start == null || end == null || start < 1 || end < start) return PagesError('Invalid page range "$token"');
    if (end > pageCount) return PagesError('Page $end is out of range; the document has $pageCount page(s)');
    for (var page = start; page <= end; page++) {
      pages.add(page);
    }
  }
  if (pages.isEmpty) return const PagesError('Select at least one page');
  return PagesOk(pages.toList()..sort());
}

/// The shortest range string for [pages], or "all" when every page is chosen.
String formatPageSelection(Iterable<int> pages, int pageCount) {
  final sorted = pages.toSet().where((p) => p >= 1 && p <= pageCount).toList()..sort();
  if (sorted.isEmpty) return '';
  if (sorted.length == pageCount) return 'all';
  final parts = <String>[];
  var start = sorted.first, previous = sorted.first;
  for (final page in sorted.skip(1)) {
    if (page == previous + 1) {
      previous = page;
      continue;
    }
    parts.add(start == previous ? '$start' : '$start-$previous');
    start = previous = page;
  }
  parts.add(start == previous ? '$start' : '$start-$previous');
  return parts.join(',');
}

/// "1-3,5" → "1–3, 5" for display.
String prettyPageSelection(String selection) =>
    selection.split(',').map((part) => part.trim().replaceFirst('-', '–')).where((part) => part.isNotEmpty).join(', ');

/// The pages with another colour or other sides, as the server stores them (at most one `page_overrides` entry for each):
/// "Colour on 2–3", "Both sides on 7–10"; or, when most pages differ from the file's own setting, "Colour except 4".
({String? color, String? sides}) describePageOverrides(Object? overrides) {
  String? color, sides;
  if (overrides is List) {
    for (final entry in overrides.whereType<Map<Object?, Object?>>()) {
      final pages = prettyPageSelection('${entry['pages'] ?? ''}');
      if (pages.isEmpty) continue;
      if (entry['color'] != null) color = entry['color'] == 'color' ? 'Colour on $pages' : 'Colour except $pages';
      if (entry['sides'] != null) sides = entry['sides'] == 'double' ? 'Both sides on $pages' : 'Both sides except $pages';
    }
  }
  return (color: color, sides: sides);
}

/// "All 12 pages" / "Pages 1–3, 5 · 4 of 12 pages".
String describePageSelection(String? selection, int? pageCount) {
  if (pageCount == null || pageCount <= 0) {
    return selection != null && selection != 'all' ? 'Pages ${prettyPageSelection(selection)}' : 'All pages';
  }
  return switch (parsePageSelection(selection, pageCount)) {
    PagesError() => 'Check the pages',
    PagesOk(:final pages) when pages.length == pageCount => pageCount == 1 ? '1 page' : 'All $pageCount pages',
    PagesOk(:final pages) => 'Pages ${prettyPageSelection(formatPageSelection(pages, pageCount))} · ${pages.length} of $pageCount pages',
  };
}
