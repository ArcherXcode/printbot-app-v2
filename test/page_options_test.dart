import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/data/models.dart';
import 'package:printbot/data/order_items.dart';
import 'package:printbot/features/checkout/catalog.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/features/checkout/quote.dart';
import 'package:printbot/features/checkout/rules.dart';
import 'package:printbot/screens/customer/options.dart';
import 'package:printbot/screens/vendor/logic/pricing.dart' hide DraftItem;
import 'package:printbot/screens/vendor/logic/pricing.dart' as pricing;
import 'package:shared_preferences/shared_preferences.dart';

/// Colour or sides for some pages of a file (docs/printing-api.md, `page_overrides`), and two-sided prices.
CheckoutCatalog _catalog({bool pageOverrides = true}) => CheckoutCatalog({
      'vendor_id': 'v1',
      'services': [
        {'service_type': 'NORMAL_PRINT', 'label': 'Documents', 'accepts': ['document', 'image'], 'paper_sizes': ['A4', 'A3'], 'allows_binding': false, 'allows_paper_type': false},
        {'service_type': 'LEGAL_DOCUMENTS', 'label': 'Legal', 'accepts': ['document'], 'paper_sizes': ['A4'], 'allows_binding': false, 'allows_paper_type': false},
      ],
      'options': {
        'paper_sizes': [
          {'key': 'A4', 'label': 'A4', 'bw_price': 2, 'color_price': 10, 'bw_double_price': 3, 'color_double_price': null},
          {'key': 'A3', 'label': 'A3', 'bw_price': 5, 'color_price': null},
        ],
      },
      'features': {'page_overrides': pageOverrides},
    });

DraftFile _file({int pages = 10, String key = 'a', PrintSettings? settings}) => DraftFile(
      key: key,
      kind: DraftFileKind.document,
      name: '$key.pdf',
      mimeType: 'application/pdf',
      localPath: '/tmp/$key.pdf',
      status: UploadStatus.uploaded,
      progress: 1,
      uploaded: UploadedInfo(
        fileId: 'f-$key',
        fileType: 'pdf',
        mimeType: 'application/pdf',
        originalName: '$key.pdf',
        size: 2048,
        pageCount: pages,
        previewUrl: '/v1/api/files/f-$key/preview',
        expiresAt: DateTime.now().add(const Duration(days: 1)).toIso8601String(),
      ),
      settings: settings ?? const PrintSettings(pageSize: 'A4', color: 'bw', copies: 1, pageSelection: 'all', sides: 'single'),
    );

const _mixed = PrintSettings(pageSize: 'A4', color: 'bw', copies: 1, pageSelection: 'all', sides: 'single', mixedColor: '2-3', mixedSides: '7-10');
const _overrides = [
  {'pages': '2-3', 'color': 'color'},
  {'pages': '7-10', 'sides': 'double'},
];

Json? _payload(DraftFile file) => buildCheckoutPayload(serviceType: 'NORMAL_PRINT', files: [file], stationery: const {});
Json _settings(DraftFile file) => asJson(asJsonList(_payload(file)!['files']).single['settings']);

void main() {
  setUp(QuoteCache.clear);

  test('only the pages that differ are sent, and the draft keeps the choice', () {
    final sent = _settings(_file(settings: _mixed));
    expect(sent['page_overrides'], _overrides);
    expect(sent.keys, isNot(contains('mixed_color')));
    expect(_settings(_file()).keys, isNot(contains('page_overrides')));
    expect(PrintSettings.fromJson(asJson(jsonDecode(jsonEncode(_mixed.toJson())))), _mixed);
    // Every page: named, never "all".
    expect(_settings(_file(pages: 4, settings: _mixed.copyWith(mixedColor: '1-4', mixedSides: null)))['page_overrides'], [
      {'pages': '1-4', 'color': 'color'},
    ]);
  });

  test('pages left out of the print are left out; an unfinished choice stops the order', () {
    expect(_settings(_file(settings: _mixed.copyWith(pageSelection: '3-6', mixedSides: null)))['page_overrides'], [
      {'pages': '3', 'color': 'color'},
    ]);
    for (final (value, message) in [
      ('', 'Choose the pages to print in colour'),
      ('11', 'Page 11 is out of range; the document has 10 page(s)'),
      ('2-', 'Invalid page range "2-"'),
    ]) {
      final file = _file(settings: _mixed.copyWith(mixedColor: value));
      expect(fileProblem(file), message);
      expect(_payload(file), isNull);
    }
    expect(fileProblem(_file(settings: _mixed.copyWith(pageSelection: '5-10'))), "These pages aren't printed. Choose the pages to print in colour");
  });

  test('dropped where the shop, the size or the service has no such choice', () {
    PrintSettings clean(CheckoutCatalog c, String service, PrintSettings s) => sanitizeSettings(c, findService(c, service)!, DraftFileKind.document, s);
    expect((clean(_catalog(), 'NORMAL_PRINT', _mixed).mixedColor, clean(_catalog(), 'NORMAL_PRINT', _mixed).mixedSides), ('2-3', '7-10'));
    final onA3 = clean(_catalog(), 'NORMAL_PRINT', _mixed.copyWith(pageSize: 'A3'));
    expect((onA3.mixedColor, onA3.mixedSides), (null, '7-10'));
    final old = clean(_catalog(pageOverrides: false), 'NORMAL_PRINT', _mixed);
    expect((old.mixedColor, old.mixedSides), (null, null));
    final legal = clean(_catalog(), 'LEGAL_DOCUMENTS', _mixed);
    expect((legal.mixedColor, legal.mixedSides), (null, null));
  });

  test('the same settings for a shorter file keep only the pages it has', () {
    final short = fitMixedPages(_mixed, 4);
    expect((short.mixedColor, short.mixedSides), ('2-3', null));
    final single = fitMixedPages(_mixed, 1);
    expect((single.mixedColor, single.mixedSides), (null, null));
  });

  test('a quote that ignored the choice is noticed', () {
    final payload = _payload(_file(settings: _mixed))!;
    Quote quote(Json settings) => Quote({
          'total_amount': 20,
          'lines': [
            {'file_id': 'f-a', 'settings': settings},
          ],
        });
    expect(quoteKeepsMixedPages(payload, quote({'color': 'bw', 'sides': 'single'})), isFalse);
    expect(quoteKeepsMixedPages(payload, quote({'color': 'bw', 'page_overrides': [_overrides.first]})), isFalse);
    expect(quoteKeepsMixedPages(payload, quote({'color': 'bw', 'page_overrides': _overrides})), isTrue);
    expect(quoteKeepsMixedPages(payload, quote({'color': 'color', 'sides': 'double'})), isTrue);
    expect(quoteKeepsMixedPages(_payload(_file())!, quote({})), isTrue);
  });

  test('words, before and after ordering', () {
    expect(describeSettings(_file(settings: _mixed), 'NORMAL_PRINT', _catalog()), ['A4', 'Colour on 2–3', 'All 10 pages', '1 copy', 'Both sides on 7–10']);
    expect(describeItemSettings({'page_size': 'A4', 'color': 'bw', 'sides': 'single', 'copies': 2, 'page_overrides': _overrides}, 10, true),
        ['A4', 'Colour on 2–3', 'All 10 pages', 'Both sides on 7–10', '2 copies']);
    expect(describeItemSettings({'page_size': 'A4', 'color': 'color', 'sides': 'double', 'page_overrides': [{'pages': '4', 'color': 'bw', 'sides': 'single'}]}, 10, true),
        ['A4', 'Colour except 4', 'All 10 pages', 'Both sides except 4', '1 copy']);
  });

  test('a two-sided price above two pages is a mistake', () {
    pricing.DraftItem item(String key, String bw, String color) =>
        pricing.DraftItem(uid: '$key-$bw', key: key, label: key, prices: {PriceField.bw: bw, PriceField.color: color}, isNew: false);
    final paper = [item('A4', '2', '0')];
    expect(doubleSidedErrors([item('A4', '3', '0')], paper), isEmpty);
    expect(doubleSidedErrors([item('A4', '4', '0')], paper), isEmpty);
    expect(doubleSidedErrors([item('A4', '5', '3')], paper), {'A4-5:bw': 'Two pages cost ₹4. Use that or less.', 'A4-5:color': "Set this size's price per page first."});
    expect(doubleSidedPreview([item('A4', '3', '0')], paper), '2 black & white A4 pages: ₹4 on two sheets, ₹3 on both sides of one.');
    expect(doubleSidedPreview([item('A4', '0', '0')], paper), isNull);
  });

  group('Options screen', () {
    late List<Json> asked;

    Future<ProviderContainer> show(WidgetTester tester, {bool offered = true, bool kept = true, Size size = const Size(390, 844), double textScale = 1}) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      asked = [];
      final draft = CheckoutState(draftId: '1', vendor: const DraftVendor(id: 'v1', name: 'Sharma Xerox'), serviceType: 'NORMAL_PRINT', files: [_file()]);
      SharedPreferences.setMockInitialValues({CheckoutController.storageKey: jsonEncode(draft.toJson())});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          quoteFetcherProvider.overrideWithValue((vendorId, payload) async {
            asked.add(payload);
            final file = asJsonList(payload['files']).single;
            final settings = asJson(file['settings']);
            return Quote({
              'total_amount': 34,
              'lines': [
                {'file_id': file['file_id'], 'amount': 34, 'settings': kept ? settings : ({...settings}..remove('page_overrides'))},
              ],
            });
          }),
          checkoutCatalogProvider.overrideWith((ref, id) async => _catalog(pageOverrides: offered)),
          checkoutVendorProvider.overrideWith((ref, id) async => Vendor({'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'is_open': true, 'is_open_now': true})),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const OptionsScreen()),
      ));
      await _settle(tester);
      return ProviderScope.containerOf(tester.element(find.byType(OptionsScreen)));
    }

    testWidgets('Mixed asks which pages, and the price follows', (tester) async {
      final container = await show(tester);
      expect(find.text('Mixed'), findsNWidgets(2));
      await _tap(tester, find.text('Mixed').first);
      expect(find.text('Choose the pages to print in colour'), findsOneWidget);
      expect(container.read(checkoutProvider).payload(), isNull);
      // Squares side by side, not one per row.
      expect(tester.getTopLeft(find.bySemanticsLabel('Page 1')).dy, tester.getTopLeft(find.bySemanticsLabel('Page 5')).dy);
      expect(tester.getSize(find.bySemanticsLabel('Page 1')).width, lessThan(60));
      await _tap(tester, find.bySemanticsLabel('Page 2'));
      await _tap(tester, find.bySemanticsLabel('Page 3'));
      expect(find.text('Pages 2–3 in colour, the other 8 in black & white'), findsOneWidget);
      await _tap(tester, find.text('Mixed').last);
      for (final page in [7, 8, 9, 10]) {
        await _tap(tester, find.bySemanticsLabel('Page $page').last);
      }
      expect(find.text('Pages 7–10 on both sides, the other 6 on one side'), findsOneWidget);
      expect(asJson(asJsonList(asked.last['files']).single['settings'])['page_overrides'], _overrides);
      // Back to one colour: the pages are forgotten.
      await _tap(tester, find.text('Black & white'));
      expect(container.read(checkoutProvider).files.single.settings.mixedColor, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('not offered by an older server', (tester) async {
      await show(tester, offered: false);
      expect(find.text('Mixed'), findsNothing);
      expect(find.text('Both sides'), findsOneWidget);
    });

    testWidgets('nothing can be paid when the quote dropped the choice', (tester) async {
      final container = await show(tester, kept: false);
      final quote = container.listen(draftQuoteProvider, (_, _) {});
      expect(quote.read().canPay, isTrue);
      await _tap(tester, find.text('Mixed').first);
      await _tap(tester, find.bySemanticsLabel('Page 2'));
      expect(quote.read().canPay, isFalse);
      expect(quote.read().error, mixedPagesNotKept);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await show(tester, size: const Size(320, 640), textScale: 1.6);
      await _tap(tester, find.text('Mixed').first);
      await _tap(tester, find.text('Mixed').last);
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await _settle(tester);
}
