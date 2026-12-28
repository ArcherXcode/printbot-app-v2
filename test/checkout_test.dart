import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/offline/network_status.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/share/shared_files.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/data/models.dart';
import 'package:printbot/features/checkout/catalog.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/features/checkout/offers.dart';
import 'package:printbot/data/page_selection.dart';
import 'package:printbot/features/checkout/payments.dart';
import 'package:printbot/features/checkout/photo.dart';
import 'package:printbot/features/checkout/pickers.dart' show photoName, withExtension, guessDocumentMime;
import 'package:printbot/features/checkout/quote.dart';
import 'package:printbot/features/checkout/rules.dart';
import 'package:printbot/screens/customer/checkout/crop_screen.dart';
import 'package:printbot/screens/customer/checkout/razorpay_checkout.dart' show parseAndroidIntent;
import 'package:printbot/screens/customer/files.dart';
import 'package:printbot/screens/customer/options.dart';
import 'package:printbot/screens/customer/photo.dart';
import 'package:printbot/screens/customer/review.dart';
import 'package:printbot/screens/customer/success.dart';
import 'package:printbot/screens/customer/share.dart';
import 'package:printbot/ui/controls.dart' show PbButton;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/design_fakes.dart';

/// A shop's catalog as `GET /vendors/:id/catalog` returns it.
CheckoutCatalog catalog() => CheckoutCatalog({
      'vendor_id': 'v1',
      'services': [
        {'service_type': 'NORMAL_PRINT', 'label': 'Documents', 'accepts': ['document', 'image'], 'paper_sizes': ['A4', 'A3'], 'allows_binding': true, 'allows_paper_type': true},
        {'service_type': 'ARCHITECTURAL_DESIGN_PRINT', 'label': 'Large format', 'accepts': ['document'], 'paper_sizes': ['A3', 'A2'], 'allows_binding': true, 'allows_paper_type': false},
        {'service_type': 'HARD_BINDING', 'label': 'Hard binding', 'accepts': ['document'], 'paper_sizes': ['A4', 'A3'], 'allows_binding': false, 'allows_paper_type': false},
        {'service_type': 'PASSPORT_PHOTOS', 'label': 'Photos', 'accepts': ['image'], 'paper_sizes': [], 'allows_binding': false, 'allows_paper_type': false},
        {'service_type': 'LEGAL_DOCUMENTS', 'label': 'Legal', 'accepts': ['document'], 'paper_sizes': ['A4'], 'allows_binding': false, 'allows_paper_type': true},
      ],
      'options': {
        'paper_sizes': [
          {'key': 'A4', 'label': 'A4', 'bw_price': 2, 'color_price': 10},
          {'key': 'A3', 'label': 'A3', 'bw_price': null, 'color_price': '20.00'},
          {'key': 'A2', 'label': 'A2', 'bw_price': 40, 'color_price': null},
        ],
        'paper_types': [
          {'key': 'bond_paper', 'label': 'Bond', 'price_per_page': 1},
          {'key': 'normal_paper', 'label': 'Standard', 'price_per_page': 0},
        ],
        'bindings': [
          {'key': 'spiral_binding', 'label': 'Spiral', 'price_per_copy': 30},
          {'key': 'staple', 'label': 'Staple', 'price_per_copy': 2},
        ],
        'hard_binding_covers': [
          {'key': 'black', 'label': 'Black cover', 'price_per_copy': 150, 'golden_border_price': 50},
          {'key': 'blue', 'label': 'Blue cover', 'price_per_copy': 150, 'golden_border_price': null},
        ],
        'photo_sizes': [
          {'key': 'stamp_photo', 'label': 'Stamp (20×25 mm)', 'photos_per_copy': 12, 'price_per_copy': 40},
          {'key': 'passport_photo', 'label': 'Passport (35×45 mm)', 'photos_per_copy': 8, 'price_per_copy': 60},
        ],
        'photo_finishes': [
          {'key': 'matte', 'label': 'Matte', 'price_per_copy': 0},
          {'key': 'glossy', 'label': 'Glossy', 'price_per_copy': 5},
        ],
      },
      'stationery_items': [
        {'id': 's1', 'name': 'Blue pen', 'category': 'PEN', 'unit_price': '10.00', 'stock_qty': 4},
      ],
    });

DraftFile uploadedFile(String key, {int pages = 12, String? selection = 'all', DraftFileKind kind = DraftFileKind.document, String? expiresAt}) => DraftFile(
      key: key,
      kind: kind,
      name: '$key.pdf',
      mimeType: 'application/pdf',
      localPath: '/tmp/$key.pdf',
      status: UploadStatus.uploaded,
      progress: 1,
      uploaded: UploadedInfo(fileId: 'f-$key', fileType: 'pdf', mimeType: 'application/pdf', originalName: '$key.pdf', size: 2048, pageCount: pages, previewUrl: '/v1/api/files/f-$key/preview', expiresAt: expiresAt),
      settings: PrintSettings(pageSize: 'A4', color: 'bw', copies: 1, pageSelection: selection, sides: 'single'),
    );

Future<ProviderContainer> container({Map<String, Object> saved = const {}, QuoteFetcher? fetch}) async {
  SharedPreferences.setMockInitialValues(saved);
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [
    preferencesProvider.overrideWithValue(prefs),
    if (fetch != null) quoteFetcherProvider.overrideWithValue(fetch),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  setUp(QuoteCache.clear);

  group('page ranges (same rules and messages as the Expo app)', () {
    List<int>? pages(String s, int count) => switch (parsePageSelection(s, count)) {
          PagesOk(:final pages) => pages,
          PagesError() => null,
        };
    String? error(String s, int count) => switch (parsePageSelection(s, count)) {
          PagesOk() => null,
          PagesError(:final message) => message,
        };

    test('parses lists and ranges, sorted and without repeats', () {
      expect(pages('all', 3), [1, 2, 3]);
      expect(pages('', 2), [1, 2]);
      expect(pages('3, 1-2, 2', 5), [1, 2, 3]);
      expect(pages(' 4 - 5 ', 5), [4, 5]);
    });

    test('explains what is wrong', () {
      expect(error('1;2', 5), 'Use only numbers, commas and ranges like 1-3');
      expect(error('3-1', 5), 'Invalid page range "3-1"');
      expect(error('1-2-3', 5), 'Invalid page range "1-2-3"');
      expect(error('0', 5), 'Invalid page range "0"');
      expect(error('6', 5), 'Page 6 is out of range; the document has 5 page(s)');
      expect(error(',', 5), 'Select at least one page');
    });

    test('formats and describes', () {
      expect(formatPageSelection([5, 1, 2, 3], 12), '1-3,5');
      expect(formatPageSelection([1, 2], 2), 'all');
      expect(prettyPageSelection('1-3,5'), '1–3, 5');
      expect(describePageSelection('1-3,5', 12), 'Pages 1–3, 5 · 4 of 12 pages');
      expect(describePageSelection('all', 12), 'All 12 pages');
      expect(describePageSelection('all', 1), '1 page');
      expect(describePageSelection('9', 3), 'Check the pages');
    });
  });

  group('checkout rules (lib/checkout/rules.ts)', () {
    final c = catalog();
    CatalogService service(String type) => findService(c, type)!;

    test('the usual settings are picked per service', () {
      expect(defaultSettings(c, service('NORMAL_PRINT'), DraftFileKind.document).toJson(),
          {'page_size': 'A4', 'color': 'bw', 'copies': 1, 'page_selection': 'all', 'sides': 'single', 'binding_type': 'none', 'paper_type': 'normal_paper'});
      expect(defaultSettings(c, service('PASSPORT_PHOTOS'), DraftFileKind.image).toJson(), {'photo_size': 'passport_photo', 'photo_finish': 'glossy', 'copies': 1});
      expect(defaultSettings(c, service('HARD_BINDING'), DraftFileKind.document).toJson(),
          {'page_size': 'A4', 'color': 'bw', 'copies': 1, 'page_selection': 'all', 'sides': 'single', 'cover_color': 'black', 'golden_border': false});
      // Large format: A3 has no black & white price, so colour; no sides; no paper type.
      expect(defaultSettings(c, service('ARCHITECTURAL_DESIGN_PRINT'), DraftFileKind.document).toJson(),
          {'page_size': 'A3', 'color': 'color', 'copies': 1, 'page_selection': 'all', 'binding_type': 'none'});
      // Legal documents print whole, without a paper type.
      expect(defaultSettings(c, service('LEGAL_DOCUMENTS'), DraftFileKind.document).toJson(), {'page_size': 'A4', 'color': 'bw', 'copies': 1, 'sides': 'single'});
    });

    test('settings the shop no longer offers are dropped', () {
      final large = service('ARCHITECTURAL_DESIGN_PRINT');
      // Spiral binding is A3 only: switching to A2 drops it.
      final onA2 = sanitizeSettings(c, large, DraftFileKind.document, const PrintSettings(pageSize: 'A2', color: 'bw', bindingType: 'spiral_binding', copies: 0));
      expect(onA2.toJson(), {'page_size': 'A2', 'color': 'bw', 'copies': 1, 'page_selection': 'all', 'binding_type': 'none'});
      // A colour the size doesn't offer falls back to the default size's (as in the Expo app).
      expect(sanitizeSettings(c, large, DraftFileKind.document, const PrintSettings(pageSize: 'A3', color: 'bw')).color, 'color');
      expect(availableBindings(c, large, 'A3').map((b) => b.key), ['spiral_binding']);
      // A golden border only where the cover has one; copies stay within 1–999; blank notes go.
      final hard = sanitizeSettings(c, service('HARD_BINDING'), DraftFileKind.document, const PrintSettings(coverColor: 'blue', goldenBorder: true, copies: 5000, notes: '  '));
      expect((hard.coverColor, hard.goldenBorder, hard.copies, hard.notes), ('blue', false, 999, null));
      expect(sanitizeSettings(c, service('PASSPORT_PHOTOS'), DraftFileKind.image, const PrintSettings(photoSize: 'gone', copies: 2)).toJson(),
          {'photo_size': 'passport_photo', 'photo_finish': 'glossy', 'copies': 2});
    });

    test('what each service takes, and where its order starts', () {
      expect(serviceAccepts(service('NORMAL_PRINT'), DraftFileKind.image), isTrue);
      expect(serviceAccepts(service('PASSPORT_PHOTOS'), DraftFileKind.document), isFalse);
      expect(firstCheckoutStep('STATIONERY_ITEMS'), '/checkout/options');
      expect(firstCheckoutStep('LEGAL_DOCUMENTS'), '/checkout/your-document');
      expect(firstCheckoutStep('PASSPORT_PHOTOS'), '/checkout/files');
      expect(serviceLabel('ARCHITECTURAL_DESIGN_PRINT'), 'Large format');
      expect(serviceLabel('NEW_THING'), 'New thing');
    });

    test('settings read as tags', () {
      final file = uploadedFile('a').copyWith(settings: const PrintSettings(pageSize: 'A4', color: 'color', copies: 2, pageSelection: '1-3', sides: 'double', bindingType: 'staple', paperType: 'bond_paper', notes: 'Staple'));
      expect(describeSettings(file, 'NORMAL_PRINT', c), ['A4', 'Colour', 'Pages 1–3 · 3 of 12 pages', '2 copies', 'Both sides', 'Staple', 'Bond', 'Note added']);
      final photo = uploadedFile('p', kind: DraftFileKind.image).copyWith(settings: const PrintSettings(photoSize: 'passport_photo', photoFinish: 'glossy', copies: 2));
      expect(describeSettings(photo, 'PASSPORT_PHOTOS', c), ['Passport (35×45 mm)', 'Glossy', '2 sheets', '16 photos']);
    });

    test('a file blocks the order until it is uploaded and its pages exist', () {
      expect(fileProblem(uploadedFile('a').copyWith(status: UploadStatus.uploading)), 'Still uploading');
      expect(fileProblem(uploadedFile('a').copyWith(status: UploadStatus.failed, error: 'No network')), 'No network');
      expect(fileProblem(uploadedFile('a', pages: 3, selection: '5')), 'Page 5 is out of range; the document has 3 page(s)');
      expect(fileProblem(uploadedFile('a')), isNull);
    });

    test('the payload is complete or null; stationery orders need an item', () {
      expect(buildCheckoutPayload(serviceType: 'NORMAL_PRINT', files: [uploadedFile('a').copyWith(status: UploadStatus.uploading)], stationery: const {}), isNull);
      expect(buildCheckoutPayload(serviceType: 'STATIONERY_ITEMS', files: const [], stationery: const {'s1': 0}), isNull);
      expect(buildCheckoutPayload(serviceType: 'STATIONERY_ITEMS', files: const [], stationery: const {'s1': 2}), {
        'service_type': 'STATIONERY_ITEMS',
        'files': <Json>[],
        'stationery_items': [
          {'item_id': 's1', 'quantity': 2},
        ],
      });
    });

    test('photo crop ratios from keys and labels', () {
      expect(photoAspect('passport_photo')?.key, '35:45');
      expect(photoAspect('custom', 'Visa (51 x 51 mm)')?.key, '51:51');
      expect(photoAspect('custom', 'Wallet (6.4×9 cm)')?.key, '64:90');
      expect(photoAspect('custom', 'Postcard'), isNull);
      expect(aspectOfSize(c, 'stamp_photo')?.key, '20:25');
      expect(formatBytes(1536), '2 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
    });

    test('prints lie down for a landscape picture, passport and stamp photos never', () {
      expect(photoAspect('photo_4x6')!.ratioFor(3000, 2000), (6, 4));
      expect(photoAspect('photo_4x6')!.ratioFor(2000, 3000), (4, 6));
      expect(photoAspect('photo_a4')!.ratioFor(3000, 2000), (297, 210));
      expect(photoAspect('passport_photo')!.ratioFor(3000, 2000), (35, 45));
      expect(photoAspect('stamp_photo')!.ratioFor(3000, 2000), (20, 25));
      // The server's answer goes first, also for a size this app doesn't know.
      CheckoutCatalog sizes(Json more) => CheckoutCatalog({'options': {'photo_sizes': [{'key': 'visa', 'label': 'Visa', ...more}]}});
      final visa = aspectOfSize(sizes({'size_mm': {'width': 50.8, 'height': 60}, 'landscape': false}), 'visa')!;
      expect((visa.key, visa.ratioFor(900, 100)), ('508:600', (508, 600)));
      expect(aspectOfSize(sizes(const {}), 'visa'), isNull);
    });

    test('small photos are pointed out below 150 DPI, as the server counts it', () {
      final passport = photoAspect('passport_photo')!, print = photoAspect('photo_4x6')!;
      expect(passport.dpiFor(350, 450), closeTo(254, 0.1));
      expect(passport.looksSoft(150, 200), isTrue);
      expect(passport.looksSoft(210, 270), isFalse);
      // The same picture is as sharp lying down as standing up.
      expect(print.dpiFor(1200, 800), closeTo(200, 0.1));
      expect(print.dpiFor(800, 1200), closeTo(200, 0.1));
      expect(print.looksSoft(800, 500), isTrue);
      expect(print.looksSoft(null, null), isFalse);
      final small = uploadedFile('p', kind: DraftFileKind.image).copyWith(width: 150, height: 193, settings: const PrintSettings(photoSize: 'passport_photo'));
      expect(photoLooksSoft(c, 'PASSPORT_PHOTOS', small), isTrue);
      expect(photoLooksSoft(c, 'NORMAL_PRINT', small), isFalse);
    });

    test('shop hours and turnaround', () {
      expect(vendorOpenState(null, null), OpenTone.open);
      expect(vendorOpenState(1, '0'), OpenTone.closedNow);
      expect(vendorOpenState(false, false), OpenTone.closed);
      expect(formatShopTime('09:00:00'), '9:00 AM');
      expect(formatShopTime('21:30:00'), '9:30 PM');
      expect(formatTurnaround(12), '12 min');
      expect(formatTurnaround(120), '2 h');
      expect(formatTurnaround(100), '1.7 h');
    });
  });

  group('photos', () {
    test('centred crops stay inside the picture', () {
      expect(centerCropRect(4000, 3000, (35, 45)), (x: 833, y: 0, width: 2333, height: 3000));
      expect(centerCropRect(3000, 6000, (4, 6)), (x: 0, y: 750, width: 3000, height: 4500));
      expect(centerCropRect(350, 450, (35, 45)), isNull);
      expect(rotatedSize(4000, 3000, 270), (3000, 4000));
      expect(normalizeRotation(-90), 270);
    });

    test('a frame moves to another print size around the same spot of the whole picture', () {
      // The left third of a landscape picture framed for a passport, zoomed in twice.
      const frame = CropResult(rotation: 0, left: 200, top: 500, width: 778, height: 1000);
      final wide = refitFrame(frame, (3000, 2000), photoAspect('photo_4x6')!);
      expect([wide.width, wide.height], [closeTo(1500, 3), closeTo(1000, 3)]);
      expect([wide.left, wide.top], [0, closeTo(500, 3)], reason: 'moved in from the edge');
      final back = refitFrame(frame, (3000, 2000), photoAspect('passport_photo')!);
      expect([back.left, back.top, back.width, back.height], [closeTo(200, 2), closeTo(500, 2), closeTo(778, 2), closeTo(1000, 2)]);
      // Turned on the crop screen: the picture stands up, and so does the print.
      final turned = refitFrame(const CropResult(rotation: 90, left: 0, top: 0, width: 2000, height: 2571), (3000, 2000), photoAspect('photo_4x6')!);
      expect((turned.rotation, turned.left, turned.top, turned.width, turned.height), (90, 0, 0, 2000, 3000));
      // Kept with the draft.
      const edit = PhotoEdit(rotation: 90, flip: true, frame: CropResult(rotation: 90, left: 1, top: 2, width: 3, height: 4));
      final file = uploadedFile('k', kind: DraftFileKind.image).copyWith(edit: edit);
      expect(DraftFile.fromJson(jsonDecode(jsonEncode(file.toJson())) as Map<String, dynamic>).edit, edit);
    });

    test('another photo size, a turn or a flip changes the setting, never the uploaded file', () async {
      // 3000×2000, framed for a passport in its left part.
      const frame = CropResult(rotation: 0, left: 200, top: 500, width: 778, height: 1000);
      final photo = uploadedFile('p', kind: DraftFileKind.image).copyWith(
        width: 3000, height: 2000, edit: const PhotoEdit(frame: frame), settings: const PrintSettings(photoSize: 'passport_photo', photoFinish: 'glossy', copies: 1));
      final c = await container(saved: {CheckoutController.storageKey: jsonEncode(CheckoutState(draftId: '1', vendor: const DraftVendor(id: 'v1', name: 'S'), serviceType: 'PASSPORT_PHOTOS', files: [photo]).toJson())});
      final checkout = c.read(checkoutProvider.notifier);
      Map<String, dynamic> sent() => (c.read(checkoutProvider).payload()!['files'] as List).single as Map<String, dynamic>;
      Map<String, dynamic> crop() => ((sent()['settings'] as Map)['photo_edit'] as Map)['crop'] as Map<String, dynamic>;
      final passport = crop();
      expect([passport['x'], passport['y'], passport['width'], passport['height']], [closeTo(200 / 3000, .001), closeTo(.25, .001), closeTo(778 / 3000, .001), closeTo(.5, .001)]);
      for (final size in ['photo_4x6', 'visa_photo', 'photo_a4', 'stamp_photo', 'passport_photo']) {
        checkout.updateSettings('p', PrintSettings(photoSize: size));
        final file = c.read(checkoutProvider).file('p')!;
        // Still the same upload, still uploaded: nothing to wait for.
        expect((file.status, file.uploaded!.fileId, file.localPath, sent()['file_id']), (UploadStatus.uploaded, 'f-p', photo.localPath, 'f-p'), reason: size);
        final shape = photoAspect(size)!, part = crop();
        final width = (part['width'] as double) * 3000, height = (part['height'] as double) * 2000;
        final (w, h) = shape.ratioFor(3000, 2000);
        expect(width / height, closeTo(w / h, .01), reason: size);
      }
      expect(crop(), passport, reason: 'changing sizes never adds up');

      // Not framed: the server cuts the middle, so there is nothing to send until it's turned.
      checkout.updateFile('p', (f) => f.copyWith(edit: const PhotoEdit()));
      expect((sent()['settings'] as Map).containsKey('photo_edit'), isFalse);
      checkout.updateFile('p', (f) => f.copyWith(edit: const PhotoEdit(rotation: 270, flip: true)));
      expect((sent()['settings'] as Map)['photo_edit'], {'rotation': 270, 'flip': true});
    });

    test('a mirrored photo sends its crop as it is seen; another service prints the whole picture', () {
      const edit = PhotoEdit(flip: true, frame: CropResult(rotation: 0, left: 0, top: 0, width: 350, height: 450));
      expect(edit.toPayload((1000, 900), photoAspect('passport_photo'), cut: true)!['crop'], {'x': .65, 'y': 0, 'width': .35, 'height': .5});
      expect(edit.toPayload((1000, 900), null, cut: false), {'rotation': 0, 'flip': true});
      expect(const PhotoEdit().toPayload((1000, 900), null, cut: true), isNull);
    });

    test('turning keeps the framed spot, and four turns come back', () {
      const size = (400, 300);
      const start = PhotoEdit(frame: CropResult(rotation: 0, left: 10, top: 20, width: 70, height: 90));
      final once = start.turn(clockwise: true, size: size);
      // The bottom goes left, the left goes to the top.
      expect((once.rotation, once.frame), (90, const CropResult(rotation: 90, left: 190, top: 10, width: 90, height: 70)));
      var edit = once;
      for (var i = 0; i < 3; i++) {
        edit = edit.turn(clockwise: true, size: size);
      }
      expect(edit, start);
      expect(once.turn(clockwise: false, size: size), start);
      // Mirrored, the picture underneath turns the other way for the customer to see it turn right.
      expect(const PhotoEdit(flip: true).turn(clockwise: true, size: size).rotation, 270);
    });

    test('photos are uploaded whole, upright and as JPEG without their EXIF data', () async {
      final folder = Directory.systemTemp.createTempSync('printbot-photo-test');
      addTearDown(() => folder.deleteSync(recursive: true));
      // 40×20: red on the left, blue on the right, saved with an EXIF "turn 90° clockwise" tag.
      final source = img.Image(width: 40, height: 20);
      img.fillRect(source, x1: 0, y1: 0, x2: 19, y2: 19, color: img.ColorRgb8(255, 0, 0));
      img.fillRect(source, x1: 20, y1: 0, x2: 39, y2: 19, color: img.ColorRgb8(0, 0, 255));
      source.exif.imageIfd.orientation = 6;
      final path = '${folder.path}/source.jpg';
      File(path).writeAsBytesSync(img.encodeJpg(source, quality: 100));
      final upright = await uprightPhoto(path, folder: folder.path);
      final u = img.decodeJpg(File(upright.path).readAsBytesSync())!;
      expect((upright.width, upright.height, u.width, u.height), (20, 40, 20, 40));
      expect(u.getPixel(10, 5).r > 150 && u.getPixel(10, 35).b > 150, isTrue);
      expect(u.exif.imageIfd.hasOrientation, isFalse, reason: 'no EXIF goes to the shop');
      expect(upright.path.endsWith('.jpg'), isTrue);
    });

    test('another service of the same shop keeps the files it prints too, uploads and extras included', () async {
      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      final uploading = uploadedFile('u', kind: DraftFileKind.image).copyWith(status: UploadStatus.uploading, progress: .4);
      for (final file in [uploadedFile('doc'), uploadedFile('pic', kind: DraftFileKind.image).copyWith(settings: const PrintSettings(pageSize: 'A4', color: 'color', copies: 3, notes: 'Matt please')), uploading]) {
        checkout.addFile(file);
      }
      checkout.setStationeryQuantity('s1', 2);
      final shop = catalog();
      final photos = keptFor(shop, findService(shop, 'PASSPORT_PHOTOS')!, c.read(checkoutProvider).files);
      expect(photos.map((f) => f.key), ['pic', 'u']);
      final before = c.read(checkoutProvider).draftId;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      checkout.switchService('PASSPORT_PHOTOS', photos);
      final draft = c.read(checkoutProvider);
      expect((draft.serviceType, draft.vendor!.id, draft.stationery['s1'], draft.draftId != before), ('PASSPORT_PHOTOS', 'v1', 2, true));
      final pic = draft.file('pic')!;
      expect((pic.status, pic.uploaded!.fileId, pic.settings.photoSize, pic.settings.pageSize, pic.settings.copies, pic.settings.notes), (UploadStatus.uploaded, 'f-pic', 'passport_photo', null, 3, 'Matt please'));
      expect((draft.file('u')!.status, draft.file('u')!.progress), (UploadStatus.uploading, .4));
      expect(c.read(lastShopProvider)!.serviceType, 'PASSPORT_PHOTOS');
    });

    test('picked photos get a readable name for the shop, as a JPEG', () {
      expect(photoName('scaled_26.jpg', 0, 1), 'Photo.jpg');
      expect(photoName('image_picker_3F2A.png', 1, 3), 'Photo 2.png');
      expect(photoName('1734567890.jpg', 0, 1), 'Photo.jpg');
      expect(photoName('passport-front.jpg', 0, 1), 'passport-front.jpg');
      expect(withExtension(photoName('IMG-20261219.heic', 0, 1), '.jpg'), 'Photo.jpg');
      expect(guessDocumentMime('Thesis.DOCX', null), 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
      expect(guessDocumentMime('notes.txt', 'text/plain'), isNull);
    });
  });

  group('the draft (lib/store/checkout-store.ts)', () {
    test('is kept on the phone; interrupted and expired uploads come back as failed', () async {
      final past = DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String();
      final future = DateTime.now().add(const Duration(hours: 20)).toUtc().toIso8601String();
      final saved = CheckoutState(
        draftId: '1',
        vendor: const DraftVendor(id: 'v1', name: 'Sharma Xerox'),
        serviceType: 'NORMAL_PRINT',
        files: [uploadedFile('ok', expiresAt: future), uploadedFile('old', expiresAt: past), uploadedFile('up').copyWith(status: UploadStatus.uploading, progress: 0.4)],
        stationery: const {'s1': 2},
        couponCode: 'WELCOME50',
        pendingPayment: PendingPayment.fromJson(const {'paymentId': 'p1', 'razorpayOrderId': 'order_1', 'amount': 120, 'vendorId': 'v1', 'startedAt': 1}),
      );
      final c = await container(saved: {CheckoutController.storageKey: jsonEncode(saved.toJson())});
      final draft = c.read(checkoutProvider);
      expect(draft.vendor!.name, 'Sharma Xerox');
      expect(draft.files.map((f) => (f.key, f.status)), [('ok', UploadStatus.uploaded), ('old', UploadStatus.failed), ('up', UploadStatus.failed)]);
      expect(draft.files[1].error, 'This upload expired. Tap retry to upload it again.');
      expect(draft.files[2].error, 'Upload was interrupted. Tap retry.');
      expect(draft.stationery, {'s1': 2});
      expect(draft.couponCode, 'WELCOME50');
      // Saved before states existed: asked about again.
      expect(draft.pendingPayment!.state, PendingPaymentState.checking);
    });

    test('a new shop starts a new draft; the same shop and service carry on', () async {
      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a'));
      checkout.setStationeryQuantity('s1', 1);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      expect(c.read(checkoutProvider).files, hasLength(1));
      expect(c.read(lastShopProvider)!.serviceType, 'NORMAL_PRINT');

      checkout.setPendingPayment(PendingPayment.fromJson(const {'razorpayOrderId': 'order_1', 'state': 'paid'}));
      checkout.begin(const DraftVendor(id: 'v2', name: 'Other'), 'PASSPORT_PHOTOS');
      final next = c.read(checkoutProvider);
      expect((next.vendor!.id, next.files.length, next.stationery.length), ('v2', 0, 0));
      expect(next.pendingPayment!.razorpayOrderId, 'order_1', reason: 'a payment that may have gone through is still followed');
      checkout.setStationeryQuantity('s1', 0);
      expect(c.read(checkoutProvider).stationery, isEmpty);
    });

    test('what the server says about a payment', () async {
      expect(paymentCheckOf(const {'status': 'paid', 'order_id': 'o1'}), isA<PaymentOrdered>().having((c) => c.orderId, 'order', 'o1'));
      expect(paymentCheckOf(const {'status': 'paid', 'refund': {'amount': '120.00'}}), isA<PaymentRefunded>().having((c) => c.amount, 'amount', 120));
      expect(paymentCheckOf(const {'status': 'paid'}), isA<PaymentPaid>());
      expect(paymentCheckOf(const {'status': 'failed', 'failure_reason': 'Card declined'}), isA<PaymentUnpaid>().having((c) => c.reason, 'reason', 'Card declined'));
      expect(paymentCheckOf(const {'status': 'created'}), isA<PaymentUnpaid>().having((c) => c.reason, 'reason', isNull));

      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a'));
      final draftId = c.read(checkoutProvider).draftId;
      final payment = PendingPayment.fromJson({'razorpayOrderId': 'order_1', 'draftId': draftId, 'startedAt': DateTime.now().millisecondsSinceEpoch});
      checkout.setPendingPayment(payment);

      checkout.applyPaymentCheck(payment, const PaymentUnpaid());
      expect(c.read(checkoutProvider).pendingPayment!.state, PendingPaymentState.unpaid);
      checkout.applyPaymentCheck(payment, const PaymentPaid());
      expect(c.read(checkoutProvider).pendingPayment!.state, PendingPaymentState.paid);
      checkout.applyPaymentCheck(payment, const PaymentUnpaid());
      expect(c.read(checkoutProvider).pendingPayment!.state, PendingPaymentState.paid, reason: 'Razorpay said paid: wait for the server');
      // The order exists: the draft it paid for is cleared.
      checkout.applyPaymentCheck(payment, const PaymentOrdered('o1'));
      expect(c.read(checkoutProvider).files, isEmpty);
      expect(c.read(checkoutProvider).pendingPayment, isNull);
    });

    test('the reviewed price is used once, and only soon after Review', () {
      armPayIntent(const ReviewedPrice(total: 120, couponCode: 'WELCOME50'));
      expect(consumePayIntent()?.couponCode, 'WELCOME50');
      expect(consumePayIntent(), isNull);
    });
  });

  group('things that change while an order is being made', () {
    test('switching service keeps an upload that finished meanwhile, and a file removed meanwhile stays gone', () async {
      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a').copyWith(status: UploadStatus.uploading, uploaded: null, progress: .3));
      checkout.addFile(uploadedFile('b'));
      final shop = catalog();
      final kept = keptFor(shop, findService(shop, 'NORMAL_PRINT')!, c.read(checkoutProvider).files);
      // The catalog took a moment: by now the upload is done and the other file was removed.
      checkout.updateFile('a', (f) => f.copyWith(status: UploadStatus.uploaded, uploaded: uploadedFile('a').uploaded, progress: 1));
      checkout.removeFile('b');
      checkout.switchService('HARD_BINDING', kept);
      final files = c.read(checkoutProvider).files;
      expect(files.map((f) => (f.key, f.status, f.uploaded?.fileId)), [('a', UploadStatus.uploaded, 'f-a')]);
    });

    test('an upload that ran out while the app was in the background can be sent again', () async {
      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a', expiresAt: '2026-12-28T10:00:00.000Z'));
      checkout.checkExpired(DateTime.utc(2026, 12, 28, 9, 29));
      expect(c.read(checkoutProvider).files.single.status, UploadStatus.uploaded);
      // The server takes no order for a file with under half an hour left.
      checkout.checkExpired(DateTime.utc(2026, 12, 28, 9, 31));
      final file = c.read(checkoutProvider).files.single;
      expect((file.status, file.uploaded, file.error), (UploadStatus.failed, null, 'This upload expired. Tap retry to upload it again.'));
    });

    test('extras are lowered to what the shop has left, or taken out, and named', () async {
      final c = await container();
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.setStationeryQuantity('s1', 3);
      expect(checkout.matchStock(catalog()), isEmpty);
      checkout.setStationeryQuantity('s1', 9);
      checkout.setStationeryQuantity('gone', 1);
      expect(checkout.matchStock(catalog()), ['Blue pen', '']);
      expect(c.read(checkoutProvider).stationery, {'s1': 4});
    });
  });

  group('coupons', () {
    Quote quote({String? applied, String? error, String funder = 'shop'}) => Quote({
          'total_amount': applied == null ? 100 : 50,
          'subtotal': 100,
          'discount': applied == null ? 0 : 50,
          'gst_included': 4.76,
          'lines': [
            {
              'file_id': 'f-a',
              'original_name': 'a.pdf',
              'pages': 12,
              'copies': 1,
              'amount': 100,
              'breakdown': [
                {'label': 'A4 B/W duplex × 12 pages', 'unit_price': 2, 'quantity': 12, 'total': 24},
              ],
            },
          ],
          'stationery': [
            {'item_id': 's1', 'name': 'Blue pen', 'unit_price': 10, 'quantity': 2, 'total': 20},
          ],
          'coupon': applied == null ? null : {'code': applied, 'summary': '50% off', 'discount': 50, 'funded_by': funder},
          'coupon_error': error == null ? null : {'code': 'COUPON_MIN_ORDER', 'message': error},
          'offers': [
            {'code': 'WELCOME50', 'summary': '50% off your first order', 'eligible': true, 'discount': 50},
            {'code': 'PRINT20', 'summary': '₹20 off ₹199+', 'eligible': false, 'reason': 'Add ₹99 more', 'discount': 20},
          ],
        });

    test('a quote reads the coupon, its error, the offers, the breakdown and the GST line', () {
      final q = quote(error: 'Orders of ₹199 or more.');
      expect(q.coupon, isNull);
      expect(q.couponError, 'Orders of ₹199 or more.');
      expect(q.offers.map((o) => (o.code, o.eligible, o.reason)), [('WELCOME50', true, null), ('PRINT20', false, 'Add ₹99 more')]);
      expect(quote(applied: 'WELCOME50').coupon!.discount, 50);
      expect(q.breakdownLines.single.entry.total, 24);
      expect(plainLabel(q.breakdownLines.single.entry.label), 'A4 Black and white both sides × 12 pages');
      expect(q.stationeryLines.single.name, 'Blue pen');
      expect(gstNote(q), 'Includes ₹4.76 GST');
      expect(gstNote(quote(applied: 'PB50', funder: 'platform')), 'Prices include GST');
    });

    test('codes are cleaned like the Expo app does, as they are typed', () {
      expect(cleanCouponCode(' welcome 50 '), 'WELCOME50');
      expect(cleanCouponCode('print-20!'), 'PRINT20');
      const formatter = CouponCodeFormatter();
      final typed = formatter.formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: 'abc-defghijklmnopqrstuvwxyz'));
      expect(typed.text, 'ABCDEFGHIJKLMNOPQRST');
    });

    test('a code is kept only when the quote applies it; a failed one never replaces a working one', () async {
      final asked = <Object?>[];
      var answer = quote(applied: 'WELCOME50');
      final c = await container(fetch: (vendorId, payload) async {
        asked.add(payload['coupon_code']);
        return answer;
      });
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a'));
      c.listen(draftQuoteProvider, (_, _) {});
      final quotes = c.read(draftQuoteProvider.notifier);

      expect((await quotes.apply('welcome50')).coupon!.code, 'WELCOME50');
      expect(asked, contains('WELCOME50'));
      expect(c.read(checkoutProvider).couponCode, 'WELCOME50');

      answer = quote(error: 'Orders of ₹199 or more.');
      final refused = await quotes.apply('PRINT20');
      expect((refused.ok, refused.message), (false, 'Orders of ₹199 or more.'));
      expect(c.read(checkoutProvider).couponCode, 'WELCOME50', reason: 'the working code stays');

      expect((await quotes.apply('  ')).message, 'Enter a code.');

      checkout.setCouponCode(null);
      expect(c.read(checkoutProvider).payload()!.containsKey('coupon_code'), isFalse);
      expect(withCoupon(c.read(checkoutProvider).payload(), 'X1')!['coupon_code'], 'X1');
    });

    test('the draft is quoted after the options settle, and the shown quote is the latest', () async {
      var calls = 0;
      final c = await container(fetch: (vendorId, payload) async {
        calls++;
        return Quote({'total_amount': (payload['files'] as List).length * 50, 'lines': <Object>[]});
      });
      final checkout = c.read(checkoutProvider.notifier);
      checkout.begin(const DraftVendor(id: 'v1', name: 'Sharma'), 'NORMAL_PRINT');
      checkout.addFile(uploadedFile('a'));
      c.listen(draftQuoteProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      expect(c.read(draftQuoteProvider).quote!.total, 50);
      expect(c.read(draftQuoteProvider).canPay, isTrue);

      checkout.addFile(uploadedFile('b'));
      expect(c.read(draftQuoteProvider).isUpdating, isTrue, reason: 'the old total is shown dimmed meanwhile');
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(c.read(draftQuoteProvider).quote!.total, 100);
      expect(c.read(draftQuoteProvider).isUpdating, isFalse);
      expect(calls, 2);
    });
  });

  test('UPI intents become app links', () {
    final parsed = parseAndroidIntent('intent://pay?pa=shop@upi&am=120#Intent;scheme=upi;package=com.phonepe.app;S.browser_fallback_url=https%3A%2F%2Fexample.org;end');
    expect(parsed.primary, 'upi://pay?pa=shop@upi&am=120');
    expect(parsed.fallback, 'https://example.org');
  });

  test('order invoices, rating and offer', () {
    final order = OrderDetail({
      'id': 'o1',
      'status': 'COMPLETED',
      'subtotal': 120,
      'discount': 18,
      'coupon': {'code': 'SHARMA15', 'discount': 18},
      'review': {'rating': 4, 'comment': 'Quick'},
      'can_review': false,
      'invoices': [
        {'id': 'i1', 'kind': 'sale', 'number': 'SX/26-27/0007', 'issued_at': '2026-12-17T10:00:00Z', 'total': 102},
        {'id': 'i2', 'kind': 'sale_credit', 'number': 'SX/CN/0001'},
      ],
    });
    expect(order.rating, 4);
    expect(order.reviewComment, 'Quick');
    expect(order.coupon!.code, 'SHARMA15');
    expect(order.invoices.map((i) => (i.label, i.isCredit)), [('Tax invoice', false), ('Credit note', true)]);
    expect(OrderDetail({'id': 'o2', 'status': 'COMPLETED', 'can_review': true}).rating, isNull);
  });

  group('screens lay out with a draft in progress', () {
    final future = DateTime.now().add(const Duration(hours: 20)).toUtc().toIso8601String();
    Quote answer(Json payload) => Quote({
          'total_amount': 100,
          'subtotal': 100,
          'discount': 0,
          'gst_included': 4.76,
          'lines': [
            for (final f in (payload['files'] as List).cast<Json>())
              {
                'file_id': f['file_id'],
                'original_name': 'a.pdf',
                'pages': 12,
                'copies': 1,
                'amount': 100,
                'breakdown': [
                  {'label': 'A4 B/W × 12 pages', 'unit_price': 2, 'quantity': 12, 'total': 24},
                ],
              },
          ],
          'stationery': <Object>[],
          'offers': [
            {'code': 'WELCOME50', 'summary': '50% off your first order', 'eligible': true, 'discount': 50},
          ],
        });

    Future<void> show(WidgetTester tester, Widget screen, {List<DraftFile>? files, List<SharedFile> shared = const [], PbDesign? design, String serviceType = 'NORMAL_PRINT', Json shop = const {}}) async {
      final draft = CheckoutState(
        draftId: '1',
        vendor: const DraftVendor(id: 'v1', name: 'Sharma Xerox'),
        serviceType: serviceType,
        files: files ?? [uploadedFile('a', expiresAt: future)],
      );
      SharedPreferences.setMockInitialValues({CheckoutController.storageKey: jsonEncode(draft.toJson())});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          quoteFetcherProvider.overrideWithValue((vendorId, payload) async => answer(payload)),
          checkoutCatalogProvider.overrideWith((ref, id) async => catalog()),
          checkoutVendorProvider.overrideWith((ref, id) async => Vendor({'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'is_open': true, 'is_open_now': true, 'estimated_wait_minutes': 15, 'address_line_1': 'MG Road', ...shop})),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light, design), home: Consumer(builder: (context, ref, _) {
          if (shared.isNotEmpty && ref.read(sharedFilesProvider).files.isEmpty) {
            Future.microtask(() => ref.read(sharedFilesProvider.notifier).receive(shared, const ['notes.txt: PrintBot prints PDF, Word (.docx) and photos']));
          }
          return screen;
        })),
      ));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('Files', (tester) async {
      await show(tester, const FilesScreen(), files: [uploadedFile('a', expiresAt: future), uploadedFile('b').copyWith(status: UploadStatus.failed, error: 'No network')]);
      expect(find.text('Your files'), findsOneWidget);
      expect(find.text('Retry upload'), findsOneWidget);
      expect(find.text("Some files didn't upload. Check your connection, then tap Retry upload."), findsOneWidget);
      expect(find.text('Add more'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Files, empty', (tester) async {
      await show(tester, const FilesScreen(), files: const []);
      expect(find.text('Add the files to print'), findsOneWidget);
      expect(find.text('Choose files'), findsOneWidget);
      expect(find.text('Add at least one file to continue.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Options (one file opens on its settings)', (tester) async {
      await show(tester, const OptionsScreen());
      expect(find.text('Print options'), findsWidgets);
      expect(find.text('Black & white'), findsOneWidget);
      expect(find.text('Copies'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Extras'), findsOneWidget);
      expect(find.text('Add items'), findsOneWidget);
      await tester.ensureVisible(find.text('Done'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Change settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Options: every file starts open; extras start closed and say what was chosen', (tester) async {
      tester.view.physicalSize = const Size(1080, 9000);
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await show(tester, const OptionsScreen(), files: [uploadedFile('a', expiresAt: future), uploadedFile('b', expiresAt: future)]);
      expect(find.text('Done'), findsNWidgets(2));
      expect(find.text('Copies'), findsNWidgets(2));
      expect(find.text('Change settings'), findsNothing);
      await tester.tap(find.text('Done').first);
      await settle();
      expect(find.text('Done'), findsOneWidget, reason: 'folding one file leaves the other open');

      final item = catalog().stationeryItems.firstWhere((item) => item.stockQty > 0);
      expect(find.text(item.name), findsNothing);
      await tester.tap(find.text('Add items'));
      await settle();
      expect(find.text(item.name), findsOneWidget);
      await tester.tap(find.text('Add').first);
      await settle();
      await tester.tap(find.text('Hide'));
      await settle();
      expect(find.text('1 × ${item.name}'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Options opened to edit the extras shows them', (tester) async {
      await show(tester, const OptionsScreen(editExtras: true));
      expect(find.text('Hide'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Options: passport photos are ordered by the full sheet', (tester) async {
      tester.view.physicalSize = const Size(1080, 4200);
      addTearDown(tester.view.reset);
      final photo = uploadedFile('p', kind: DraftFileKind.image).copyWith(settings: const PrintSettings(photoSize: 'passport_photo', photoFinish: 'glossy', copies: 1));
      await show(tester, const OptionsScreen(), files: [photo], serviceType: 'PASSPORT_PHOTOS');
      expect(find.textContaining('Sheet of 8 photos · '), findsOneWidget);
      expect(find.text('Sheets'), findsOneWidget);
      expect(find.text('Copies'), findsNothing);
      expect(find.text('Minimum 8 photos: one full sheet'), findsOneWidget);
      expect(find.text('You get 8 photos on 1 sheet of 8.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Review', (tester) async {
      await show(tester, const ReviewScreen());
      expect(find.text('Review your order'), findsOneWidget);
      expect(find.text('Pay ₹100'), findsOneWidget);
      expect(find.text('Offers'), findsOneWidget);
      expect(find.text('WELCOME50'), findsOneWidget);
      expect(find.text('Usually ready in about 15 min'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Review while the shop is closed: it says so, and the customer can still pay', (tester) async {
      await show(tester, const ReviewScreen(), shop: {'is_open_now': false, 'opening_time': '09:00:00', 'closing_time': '21:00:00'});
      expect(find.text('Closed now · Opens at 9:00 am'), findsOneWidget);
      expect(find.textContaining('first hour after opening'), findsOneWidget);
      expect(tester.widget<PbButton>(find.ancestor(of: find.text('Pay ₹100'), matching: find.byType(PbButton))).onPressed, isNotNull);

      await tester.pumpWidget(const SizedBox());
      await show(tester, const ReviewScreen(), shop: {'is_open': false, 'is_open_now': false, 'opening_time': '09:00:00', 'closing_time': '21:00:00'});
      expect(find.text("Closed, and we don't know when it opens"), findsOneWidget);
      expect(find.textContaining('9:00 am'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Review offline: Pay is off and says why; an upload is refused, not started (docs/offline.md)', (tester) async {
      await show(tester, const ReviewScreen());
      final container = ProviderScope.containerOf(tester.element(find.byType(ReviewScreen)));
      container.read(networkStatusProvider.notifier).device(false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("You're offline. Paying needs an internet connection."), findsOneWidget);
      final pay = tester.widget<PbButton>(find.ancestor(of: find.text('Pay ₹100'), matching: find.byType(PbButton)));
      expect(pay.onPressed, isNull);

      await container.read(checkoutProvider.notifier).startUpload('a');
      final file = container.read(checkoutProvider).file('a')!;
      expect(file.status, UploadStatus.failed);
      expect(file.error, "You're offline. Uploading needs an internet connection.");

      container.read(networkStatusProvider.notifier).device(true);
      container.read(networkStatusProvider.notifier).report(true);
      // The hint cross-fades to the next one (the refused upload left a file to send again).
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text("You're offline. Paying needs an internet connection."), findsNothing);
      expect(find.text('Finish uploading your files to pay.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Review: a design file can hide the "Pickup" section', (tester) async {
      final design = PbDesign.fromJson(withValue(builtInDesignJson(), 'sections.review.pickup', false), version: 2, versionId: 'v2');
      await show(tester, const ReviewScreen(), design: design);
      expect(find.text('Review your order'), findsOneWidget);
      expect(find.text('Pay ₹100'), findsOneWidget);
      expect(find.text('Pickup'), findsNothing);
      expect(find.text('Usually ready in about 15 min'), findsNothing);
      expect(find.text('Offers'), findsOneWidget, reason: 'only the pickup section goes');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Order sent: "What happens next", and a design file can hide it', (tester) async {
      await show(tester, const SuccessScreen(orderId: 'order-1'));
      expect(find.text('What happens next'), findsOneWidget);
      expect(find.text('We keep you posted'), findsOneWidget);
      await show(tester, const SuccessScreen(orderId: 'order-1'), design: PbDesign.fromJson(withValue(builtInDesignJson(), 'sections.success.what_happens_next', false), version: 2, versionId: 'v2'));
      expect(find.text('What happens next'), findsNothing);
      expect(find.text('We keep you posted'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Share', (tester) async {
      await show(tester, const ShareScreen(), shared: const [SharedFile(path: '/tmp/x.pdf', name: 'Lease.pdf', mimeType: 'application/pdf', size: 2048, isImage: false)]);
      expect(find.text('Print this document'), findsOneWidget);
      expect(find.text('Lease.pdf'), findsOneWidget);
      expect(find.text('Add to your order'), findsOneWidget);
      expect(find.text("Some files can't be printed"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit photo lays out while the photo is still being measured', (tester) async {
      final photo = uploadedFile('p', kind: DraftFileKind.image).copyWith(settings: const PrintSettings(photoSize: 'passport_photo', copies: 1));
      final draft = CheckoutState(draftId: '1', vendor: const DraftVendor(id: 'v1', name: 'Sharma Xerox'), serviceType: 'PASSPORT_PHOTOS', files: [photo]);
      SharedPreferences.setMockInitialValues({CheckoutController.storageKey: jsonEncode(draft.toJson())});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(initialLocation: '/checkout/photo?key=p', routes: [GoRoute(path: '/checkout/photo', builder: (_, _) => const PhotoScreen())]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          checkoutCatalogProvider.overrideWith((ref, id) async => catalog()),
        ],
        child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text('Edit photo'), findsOneWidget);
      expect(find.text('Updating'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Crop: the frame keeps the ratio and Done gives the framed rectangle', (tester) async {
      CropResult? result;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(builder: (context) => Center(
              child: TextButton(
                onPressed: () async => result = await CropScreen.open(context, path: '/tmp/missing.jpg', size: (400, 300), aspect: const PhotoShape(35, 45), label: 'Passport photo'),
                child: const Text('open'),
              ),
            )),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Passport photo · 35:45'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      // The whole height, centred: 300 × 35/45 ≈ 233 wide.
      expect(result, isNotNull);
      expect((result!.rotation, result!.top, result!.height), (0, 0, 300));
      expect(result!.width, closeTo(233, 1));
      expect(result!.left, closeTo(83, 1));
    });

    testWidgets('Crop: a 4×6 frame lies down for a landscape photo and stands up once it is turned', (tester) async {
      CropResult? result;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(builder: (context) => TextButton(
              onPressed: () async => result = await CropScreen.open(context, path: '/tmp/missing.jpg', size: (400, 300), aspect: photoAspect('photo_4x6')!, label: '4×6'),
              child: const Text('open'),
            )),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('4×6 · 6:4'), findsOneWidget);
      await tester.tap(find.text('Rotate right'));
      await tester.pumpAndSettle();
      expect(find.text('4×6 · 4:6'), findsOneWidget);
      await tester.tap(find.text('Rotate left'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect((result!.rotation, result!.left, result!.width), (0, 0, 400));
      expect(result!.height, closeTo(267, 1));
    });

    testWidgets('Crop: opens where the frame was put before, or turned', (tester) async {
      const before = CropResult(rotation: 90, left: 40, top: 100, width: 140, height: 180);
      CropResult? result;
      Future<void> open({CropResult? start, int rotation = 0}) async {
        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Builder(builder: (context) => TextButton(
                onPressed: () async => result = await CropScreen.open(context, path: '/tmp/missing.jpg', size: (400, 300), aspect: const PhotoShape(35, 45), start: start, rotation: rotation),
                child: const Text('open'),
              )),
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open(start: before);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(result!.rotation, 90);
      expect([result!.left, result!.top, result!.width, result!.height], [closeTo(40, 1), closeTo(100, 1), closeTo(140, 1), closeTo(180, 1)]);
      await open(rotation: 450);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect((result!.rotation, result!.left, result!.width), (90, 0, 300));
    });

    testWidgets('Edit photo: Adjust photo moves the frame of a photo that was cropped around its middle', (tester) async {
      final folder = Directory.systemTemp.createTempSync('printbot-adjust-test');
      addTearDown(() => folder.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => folder.path);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      // 600×400 as shared from another app: blue on the left (what should print), red elsewhere.
      final picture = img.Image(width: 600, height: 400);
      img.fill(picture, color: img.ColorRgb8(255, 0, 0));
      img.fillRect(picture, x1: 0, y1: 0, x2: 149, y2: 399, color: img.ColorRgb8(0, 0, 255));
      final whole = '${folder.path}/whole.jpg';
      File(whole).writeAsBytesSync(img.encodeJpg(picture, quality: 100));
      final photo = uploadedFile('p', kind: DraftFileKind.image).copyWith(localPath: whole, settings: const PrintSettings(photoSize: 'passport_photo', copies: 1));
      final draft = CheckoutState(draftId: '1', vendor: const DraftVendor(id: 'v1', name: 'Sharma Xerox'), serviceType: 'PASSPORT_PHOTOS', files: [photo]);
      SharedPreferences.setMockInitialValues({CheckoutController.storageKey: jsonEncode(draft.toJson())});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(initialLocation: '/checkout/photo?key=p', routes: [GoRoute(path: '/checkout/photo', builder: (_, _) => const PhotoScreen())]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(prefs),
          checkoutCatalogProvider.overrideWith((ref, id) async => catalog()),
        ],
        child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router),
      ));
      // Real time for the picture work, then frames for the screens.
      Future<void> until(Finder finder) async {
        for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 500));
      }

      await until(find.text('Done'));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.ensureVisible(find.text('Adjust photo'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Adjust photo'));
      await until(find.text('Crop photo'));
      await tester.drag(find.bySemanticsLabel(RegExp('^Photo in the crop frame')), const Offset(900, 0));
      await tester.pump();
      await tester.tap(find.text('Done').last);
      await until(find.text('Save photo'));
      final container = ProviderScope.containerOf(tester.element(find.byType(PhotoScreen)));
      await tester.tap(find.text('Save photo'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(milliseconds: 300));
      final file = container.read(checkoutProvider).file('p')!;
      // Only the setting changed: the photo stays as it was uploaded.
      expect((file.localPath, file.status, file.uploaded!.fileId, file.edit.frame?.left), (whole, UploadStatus.uploaded, 'f-p', 0));
      final cut = file.edit.cutFor(file.pixels!, photoAspect('passport_photo'));
      expect([cut.left, cut.width, cut.height], [0, closeTo(311, 1), 400]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
