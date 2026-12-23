import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/api_client.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/auth/token_store.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/vendor/data/shop_files.dart';
import 'package:printbot/screens/vendor/data/vendor_api.dart';
import 'package:printbot/screens/vendor/order_file.dart';
import 'package:printbot/ui/ui.dart';

/// Shop file viewing through print sessions in view mode (backend docs/printing-api.md), against the API faked at the
/// HTTP layer: a small print-session server with its own clock, sessions that end after 15 minutes, and errors on
/// demand. Nothing leaves the test.
void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('view sessions', () {
    test('opens a view session, then fetches the file through it (never GET /files/:id)', () async {
      final t = _Setup();
      final file = await t.files.open(orderId: 'o1', fileId: 'f-pdf', orderItem: _orderItems[0]);
      expect(file.bytes, _pdfBytes);
      expect(file.format, 'pdf');
      expect(file.pageCount, 3);
      expect(file.convertedFrom, isNull);
      expect(t.server.log, ['POST /vendor/orders/o1/print-session {"mode":"view"}', 'GET /print/sessions/sess-1/items/i-pdf/content']);
      expect(t.server.authorizations.toSet(), {'Bearer token'});
      expect(t.server.log.any((line) => line.contains('/files/')), isFalse);
    });

    test('finds the item by order item id, or by file id when the order is not loaded', () async {
      final t = _Setup();
      expect((await t.files.open(orderId: 'o1', fileId: 'f-img')).format, 'image');
      expect((await t.files.open(orderId: 'o1', fileId: 'other', orderItem: {'id': 'i-pdf', 'file_id': 'other'})).format, 'pdf');
    });

    test('one session serves every file of the order while it lasts, even when asked at the same time', () async {
      final t = _Setup();
      final both = await Future.wait([
        t.files.open(orderId: 'o1', fileId: 'f-pdf'),
        t.files.open(orderId: 'o1', fileId: 'f-img'),
      ]);
      expect(both.map((f) => f.format), ['pdf', 'image']);
      t.advance(const Duration(minutes: 10));
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      expect(t.server.sessionsOpened, 1);
      expect(t.server.contentServed, 3);
    });

    test('another order gets its own session', () async {
      final t = _Setup();
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      await t.files.open(orderId: 'o2', fileId: 'f-pdf');
      expect(t.server.log.where((line) => line.startsWith('POST')).toList(), [
        'POST /vendor/orders/o1/print-session {"mode":"view"}',
        'POST /vendor/orders/o2/print-session {"mode":"view"}',
      ]);
    });

    test('a session with less than a minute left is opened again before fetching', () async {
      final t = _Setup();
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      t.advance(const Duration(minutes: 14, seconds: 30));
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      expect(t.server.log, [
        'POST /vendor/orders/o1/print-session {"mode":"view"}',
        'GET /print/sessions/sess-1/items/i-pdf/content',
        'POST /vendor/orders/o1/print-session {"mode":"view"}',
        'GET /print/sessions/sess-2/items/i-pdf/content',
      ]);
    });

    test('a session the server has ended is opened again without the shop noticing', () async {
      final t = _Setup();
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      // The phone's clock is behind: to the phone the session has 10 minutes left, the server ended it.
      t.server.now = t.server.now.add(const Duration(minutes: 16));
      t.advance(const Duration(minutes: 4));
      final file = await t.files.open(orderId: 'o1', fileId: 'f-img');
      expect(file.format, 'image');
      expect(t.server.log.skip(2), [
        'GET /print/sessions/sess-1/items/i-img/content',
        'POST /vendor/orders/o1/print-session {"mode":"view"}',
        'GET /print/sessions/sess-2/items/i-img/content',
      ]);
    });

    test('a phone clock that runs ahead only opens sessions sooner', () async {
      final t = _Setup(phoneAhead: const Duration(minutes: 20));
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      expect(t.server.sessionsOpened, 2);
      expect(t.server.contentServed, 2);
    });

    test('ended twice in a row: a problem worth trying again', () async {
      final t = _Setup();
      t.server.failNext('content', 404, 'PRINT_SESSION_NOT_FOUND', "This print session has ended. Open the order's Print view again.", times: 2);
      await t.expectProblem('f-pdf', ShopFileIssue.failed);
      expect(t.server.sessionsOpened, 2);
      // Forgotten: the next try starts with a new session.
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      expect(t.server.sessionsOpened, 3);
    });

    test('a new (PAID) order opens through a view session, so the shop can check it before accepting', () async {
      final t = _Setup()..server.orderStatus = 'PAID';
      final file = await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      expect(file.format, 'pdf');
      expect(file.bytes, _pdfBytes);
      expect(t.server.log.first, 'POST /vendor/orders/o1/print-session {"mode":"view"}');
      // Accepted meanwhile: the same session keeps working.
      t.server.orderStatus = 'ACCEPTED';
      expect((await t.files.open(orderId: 'o1', fileId: 'f-img')).format, 'image');
      expect(t.server.sessionsOpened, 1);
    });

    test('ORDER_NOT_PRINTABLE: already printed, cancelled; a new order on an API from before view sessions on new orders', () async {
      final t = _Setup()..server.orderStatus = 'READY';
      final problem = await t.expectProblem('f-pdf', ShopFileIssue.notPrintable);
      expect(problem.serverMessage, 'This order is READY: printing is finished');
      expect(t.server.contentServed, 0);
      expect(shopFileProblemCopy(problem, orderStatus: 'READY').title, 'This order is printed.');
      expect(shopFileProblemCopy(problem, orderStatus: 'REJECTED').title, 'This order is closed.');
      expect(shopFileProblemCopy(problem, orderStatus: 'READY').retry, isFalse);

      // An older API refuses new orders: accept it first.
      t.server
        ..orderStatus = 'PAID'
        ..viewsNewOrders = false;
      final refused = await t.expectProblem('f-pdf', ShopFileIssue.notPrintable);
      expect(refused.serverMessage, 'Accept this order before printing it');
      expect(shopFileProblemCopy(refused, orderStatus: 'PAID').title, 'Accept the order to see its files.');
      expect(shopFileProblemCopy(refused, orderStatus: 'PAID').retry, isFalse);

      // Accepted meanwhile: it opens.
      t.server.orderStatus = 'ACCEPTED';
      expect((await t.files.open(orderId: 'o1', fileId: 'f-pdf')).format, 'pdf');

      // Rejected after the session opened: the content route refuses it, and the session is dropped.
      t.server.orderStatus = 'REJECTED';
      await t.expectProblem('f-img', ShopFileIssue.notPrintable);
      t.server.orderStatus = 'PRINTING';
      await t.files.open(orderId: 'o1', fileId: 'f-img');
      expect(t.server.sessionsOpened, 2);
    });

    test('SEALED_DOCUMENT: never fetched; also when the content route says so', () async {
      final t = _Setup();
      await t.expectProblem('f-legal', ShopFileIssue.sealed);
      expect(t.server.contentServed, 0);
      t.server.failNext('content', 409, 'SEALED_DOCUMENT', 'Legal documents are end-to-end encrypted: open this one on a set-up device to print it');
      await t.expectProblem('f-pdf', ShopFileIssue.sealed);
    });

    test('Word files: shown as their PDF, or "ask the customer for a PDF"', () async {
      final converted = _Setup(docx: _docxConverted);
      final file = await converted.files.open(orderId: 'o1', fileId: 'f-docx');
      expect(file.format, 'pdf');
      expect(file.convertedFrom, 'docx');

      final off = _Setup(docx: _docxUnavailable('NEEDS_PDF'));
      final needsPdf = await off.expectProblem('f-docx', ShopFileIssue.needsPdf);
      expect(off.server.contentServed, 0);
      expect(shopFileProblemCopy(needsPdf).message, 'Ask the customer for a PDF.');

      final failed = _Setup(docx: _docxUnavailable('CONVERSION_FAILED'));
      final problem = await failed.expectProblem('f-docx', ShopFileIssue.conversionFailed);
      expect(failed.server.contentServed, 0);
      expect(shopFileProblemCopy(problem).message, 'Ask the customer for a PDF.');
    });

    test('a Word verdict from an earlier session is checked once with a new session (conversion may be on now)', () async {
      final t = _Setup(docx: _docxUnavailable('NEEDS_PDF'));
      await t.files.open(orderId: 'o1', fileId: 'f-pdf');
      await t.expectProblem('f-docx', ShopFileIssue.needsPdf);
      expect(t.server.sessionsOpened, 2, reason: 'the reused session said NEEDS_PDF: asked once more');
      await t.expectProblem('f-docx', ShopFileIssue.needsPdf);
      expect(t.server.sessionsOpened, 3);
      t.server.items[2] = _docxConverted;
      final file = await t.files.open(orderId: 'o1', fileId: 'f-docx');
      expect(file.convertedFrom, 'docx');
      expect(t.server.sessionsOpened, 4);
      // Final verdicts aren't asked again.
      await t.expectProblem('f-legal', ShopFileIssue.sealed);
      await t.expectProblem('f-gone', ShopFileIssue.fileExpired);
      expect(t.server.sessionsOpened, 4);
    });

    test('CONVERSION_BUSY: the content route is still asked (it converts too); busy again means try later', () async {
      final t = _Setup(docx: _docxUnavailable('CONVERSION_BUSY'));
      t.server.failNext('content', 409, 'CONVERSION_BUSY', 'Word conversion is busy');
      final problem = await t.expectProblem('f-docx', ShopFileIssue.conversionBusy);
      expect(shopFileProblemCopy(problem).retry, isTrue);
      final file = await t.files.open(orderId: 'o1', fileId: 'f-docx');
      expect(file.format, 'pdf');
      expect(t.server.sessionsOpened, 1);
    });

    test('FILE_EXPIRED: from the session item, or 410 from the content route', () async {
      final t = _Setup();
      await t.expectProblem('f-gone', ShopFileIssue.fileExpired);
      expect(t.server.contentServed, 0);
      t.server.failNext('content', 410, 'FILE_EXPIRED', "The customer's file has expired");
      await t.expectProblem('f-pdf', ShopFileIssue.fileExpired);
    });

    test('rate limits say when to try again', () async {
      final t = _Setup();
      t.server.failNext('session', 429, 'HTTP_429', 'ThrottlerException: Too Many Requests', retryAfter: '120');
      final problem = await t.expectProblem('f-pdf', ShopFileIssue.rateLimited);
      expect(problem.retryAfterSeconds, 120);
      expect(shopFileProblemCopy(problem).message, endsWith('Try again in 2 minutes.'));
      expect(shopFileProblemCopy(const ShopFileProblem(ShopFileIssue.rateLimited, retryAfterSeconds: 30)).message, endsWith('Try again in a minute.'));
      expect(shopFileProblemCopy(const ShopFileProblem(ShopFileIssue.rateLimited)).message, endsWith('Try again in a few minutes.'));
      t.server.failNext('content', 429, 'HTTP_429', 'ThrottlerException: Too Many Requests', retryAfter: '600');
      expect((await t.expectProblem('f-pdf', ShopFileIssue.rateLimited)).retryAfterSeconds, 600);
    });

    test('offline and timeouts', () async {
      final t = _Setup();
      t.server.offline = true;
      await t.expectProblem('f-pdf', ShopFileIssue.offline);
      t.server.offline = false;
      t.server.timeoutNext = true;
      await t.expectProblem('f-pdf', ShopFileIssue.slow);
      expect((await t.files.open(orderId: 'o1', fileId: 'f-pdf')).format, 'pdf');
    });

    test('not approved, not this shop\'s order, not on the order, server errors', () async {
      final t = _Setup();
      t.server.failNext('session', 403, 'HTTP_403', 'Your shop is not approved, so it cannot take orders');
      await t.expectProblem('f-pdf', ShopFileIssue.notApproved);
      t.server.failNext('session', 404, 'HTTP_404', 'Order not found');
      await t.expectProblem('f-pdf', ShopFileIssue.notFound);
      await t.expectProblem('f-unknown', ShopFileIssue.notFound);
      t.server.failNext('content', 404, 'HTTP_404', 'This item is not part of the print session');
      await t.expectProblem('f-pdf', ShopFileIssue.notFound);
      t.server.failNext('content', 500, 'HTTP_500', 'Internal server error');
      await t.expectProblem('f-pdf', ShopFileIssue.failed);
    });

    test('an API without print sessions (before the printing routes are on): GET /files/:id as before', () async {
      final t = _Setup()..server.printSessions = false;
      final file = await t.files.open(orderId: 'o1', fileId: 'f-pdf', orderItem: _orderItems[0]);
      expect(file.format, 'pdf');
      expect(file.bytes, _pdfBytes);
      expect(t.server.log.last, 'GET /files/f-pdf');
      expect((await t.files.open(orderId: 'o1', fileId: 'f-img', orderItem: _orderItems[1])).format, 'image');
      await t.expectProblem('f-docx', ShopFileIssue.wordFile, orderItem: _orderItems[2]);
      await t.expectProblem('f-legal', ShopFileIssue.sealed, orderItem: _orderItems[3]);
      await t.expectProblem('f-pdf', ShopFileIssue.failed);
      t.server.failNext('file', 403, 'HTTP_403', 'File expired');
      await t.expectProblem('f-pdf', ShopFileIssue.fileExpired, orderItem: _orderItems[0]);
      expect(t.server.log.where((line) => line.startsWith('GET /files/')).length, 3);
    });

    test('every problem has wording; the ones worth retrying offer it', () {
      for (final issue in ShopFileIssue.values) {
        final copy = shopFileProblemCopy(ShopFileProblem(issue));
        expect(copy.title, isNotEmpty, reason: issue.name);
        expect(copy.message, isNotEmpty, reason: issue.name);
        final retries = {ShopFileIssue.conversionBusy, ShopFileIssue.rateLimited, ShopFileIssue.offline, ShopFileIssue.slow, ShopFileIssue.failed}.contains(issue);
        expect(copy.retry, retries, reason: issue.name);
      }
      expect(shopFileProblemCopy(const ShopFileProblem(ShopFileIssue.sealed)).message, contains('set-up device'));
      expect(shopFileProblemCopy(const ShopFileProblem(ShopFileIssue.wordFile)).title, "This phone can't show Word files.");
    });

    test('new, accepted and printing orders open their files; finished and cancelled ones don\'t', () {
      expect(shopCanOpenFiles('PAID'), isTrue);
      expect(shopCanOpenFiles('ACCEPTED'), isTrue);
      expect(shopCanOpenFiles('printing'), isTrue);
      for (final status in ['READY', 'COMPLETED', 'UNCOLLECTED', 'REJECTED', 'REFUNDED', 'EXPIRED', null]) {
        expect(shopCanOpenFiles(status), isFalse, reason: '$status');
      }
    });
  });

  group('file screen', () {
    testWidgets('opens the PDF from memory, view only, with where to print', (tester) async {
      final semantics = tester.ensureSemantics();
      final t = _Setup();
      await _pumpScreen(tester, t, 'f-pdf');
      expect(find.text('Thesis.pdf'), findsOneWidget);
      expect(find.text('pdf · ${_pdfBytes.length} bytes'), findsOneWidget);
      expect(find.text('View only. $printOnComputerNote'), findsOneWidget);
      expect(find.semantics.byLabel(RegExp(r'^PDF, 3 pages, view only')), findsOne);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(t.server.log.any((line) => line.contains('/files/')), isFalse);
      semantics.dispose();
      await _finish(tester);
    });

    testWidgets('a photo, and a Word file shown as its PDF', (tester) async {
      final semantics = tester.ensureSemantics();
      final t = _Setup(docx: _docxConverted);
      await _pumpScreen(tester, t, 'f-img');
      expect(find.text('image · ${_imgBytes.length} bytes'), findsOneWidget);
      expect(find.semantics.byLabel(RegExp(r'^Photo, view only')), findsOne);
      await _finish(tester);
      await _pumpScreen(tester, t, 'f-docx');
      expect(find.text("Shown as a PDF made from the customer's Word file. View only. $printOnComputerNote"), findsOneWidget);
      expect(t.server.sessionsOpened, 1, reason: 'both files through one session');
      semantics.dispose();
      await _finish(tester);
    });

    testWidgets('a new order: the file opens, check it, then accept or reject', (tester) async {
      final t = _Setup()..server.orderStatus = 'PAID';
      await _pumpScreen(tester, t, 'f-pdf', orderStatus: 'PAID');
      expect(find.text('pdf · ${_pdfBytes.length} bytes'), findsOneWidget);
      expect(find.text('View only. $checkThenDecideNote'), findsOneWidget);
      expect(find.text('Accept the order to see its files.'), findsNothing);
      expect(t.server.contentServed, 1);
      await _finish(tester);
    });

    testWidgets('a new order on an API from before view sessions on new orders: accept it first', (tester) async {
      final t = _Setup()
        ..server.orderStatus = 'PAID'
        ..server.viewsNewOrders = false;
      await _pumpScreen(tester, t, 'f-pdf', orderStatus: 'PAID');
      expect(find.text('Accept the order to see its files.'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(t.server.contentServed, 0);
      await _finish(tester);
    });

    testWidgets('Word file without conversion: ask the customer for a PDF', (tester) async {
      final t = _Setup(docx: _docxUnavailable('NEEDS_PDF'));
      await _pumpScreen(tester, t, 'f-docx');
      expect(find.text("This Word file can't be shown."), findsOneWidget);
      expect(find.text('Ask the customer for a PDF.'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('offline, then Try again once back', (tester) async {
      final t = _Setup()..server.offline = true;
      await _pumpScreen(tester, t, 'f-pdf');
      expect(find.text("You're offline."), findsOneWidget);
      t.server.offline = false;
      await tester.tap(find.text('Try again'));
      await _settle(tester);
      expect(find.text('pdf · ${_pdfBytes.length} bytes'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('a drawing that fails is tried again from the bytes already here', (tester) async {
      final t = _Setup();
      _StubView.failFirst = true;
      addTearDown(() => _StubView.failFirst = false);
      await _pumpScreen(tester, t, 'f-pdf');
      expect(find.text("Couldn't open this file here."), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await _settle(tester);
      expect(find.text('pdf · ${_pdfBytes.length} bytes'), findsOneWidget);
      expect(t.server.contentServed, 1, reason: 'drawn again without asking the server');
      await _finish(tester);
    });

    for (final brightness in Brightness.values) {
      testWidgets('${brightness.name}: contrast, tap targets and labels, open and refused', (tester) async {
        final semantics = tester.ensureSemantics();
        final t = _Setup();
        await _pumpScreen(tester, t, 'f-pdf', brightness: brightness);
        await _guidelines(tester);
        await _finish(tester);
        t.server.orderStatus = 'READY';
        t.files.forget('o1');
        await _pumpScreen(tester, t, 'f-img', brightness: brightness, orderStatus: 'READY');
        expect(find.text('This order is printed.'), findsOneWidget);
        await _guidelines(tester);
        semantics.dispose();
        await _finish(tester);
      });
    }

    testWidgets('200% text: nothing overflows', (tester) async {
      final t = _Setup();
      await _pumpScreen(tester, t, 'f-pdf', textScale: 2);
      expect(tester.takeException(), isNull);
      await _finish(tester);
      t.server.offline = true;
      t.files.forget('o1');
      await _pumpScreen(tester, t, 'f-img', textScale: 2);
      expect(find.text("You're offline."), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });
  });
}

// ---------------------------------------------------------------------------------------------------------------

final _pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 thesis'));
final _imgBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
final _docxPdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 converted'));

/// The order as `GET /orders/:id` gives it to the shop.
final _orderItems = <Json>[
  {'id': 'i-pdf', 'file_id': 'f-pdf', 'type': 'document', 'original_name': 'Thesis.pdf', 'page_count': 3},
  {'id': 'i-img', 'file_id': 'f-img', 'type': 'photo', 'original_name': 'Passport.jpg', 'page_count': 1},
  {'id': 'i-docx', 'file_id': 'f-docx', 'type': 'document', 'original_name': 'Notes.docx', 'page_count': 2},
  {'id': 'i-legal', 'file_id': 'f-legal', 'type': 'document', 'sealed': true, 'page_count': 1},
  {'id': 'i-gone', 'file_id': 'f-gone', 'type': 'document', 'original_name': 'Old.pdf', 'page_count': 1},
];

Json _sessionItem(String id, String fileId, String kind, Json content, {bool sealed = false, int pages = 1, String? label}) => {
      'order_item_id': id,
      'position': 1,
      'label': label ?? '$id.$kind',
      'kind': kind == 'image' ? 'image' : 'document',
      'file': {'id': fileId, 'kind': kind, 'page_count': pages, 'sealed': sealed, 'available': true},
      'content': content,
      'print_settings': {'page_size': 'A4'},
      'notes': null,
      'warnings': <Json>[],
      'error': null,
      'batches': <Json>[],
    };

Json _available(String format, int pages, {String? convertedFrom}) =>
    {'available': true, 'format': format, 'page_count': pages, 'path': '/v1/api/print/sessions/x/items/y/content', 'converted_from': ?convertedFrom, 'code': null, 'message': null};

Json _unavailable(String code, String message) => {'available': false, 'code': code, 'message': message};

final _docxConverted = _sessionItem('i-docx', 'f-docx', 'docx', _available('pdf', 2, convertedFrom: 'docx'), pages: 2);
Json _docxUnavailable(String code) => _sessionItem('i-docx', 'f-docx', 'docx', _unavailable(code, 'Word files can\'t be printed from PrintBot yet.'), pages: 2);

class _Hooks implements SessionHooks {
  @override
  String? get accessToken => 'token';
  @override
  void onAccessToken(String token) {}
  @override
  void onSessionExpired() {}
}

/// A print-session server: sessions end 15 minutes after opening (on its own clock), content needs a live session and
/// a printable order, and any route can be told to fail next.
class _PrintServer implements HttpClientAdapter {
  _PrintServer({required this.now, Json? docx}) : items = [
          _sessionItem('i-pdf', 'f-pdf', 'pdf', _available('pdf', 3), pages: 3, label: 'Thesis.pdf'),
          _sessionItem('i-img', 'f-img', 'image', _available('image', 1), label: 'Passport.jpg'),
          docx ?? _docxConverted,
          _sessionItem('i-legal', 'f-legal', 'pdf', _unavailable('SEALED_DOCUMENT', 'Legal documents are end-to-end encrypted'), sealed: true, label: 'Legal document 1'),
          _sessionItem('i-gone', 'f-gone', 'pdf', _unavailable('FILE_EXPIRED', "The customer's file has expired")),
        ];

  DateTime now;
  String orderStatus = 'ACCEPTED';
  bool printSessions = true, offline = false, timeoutNext = false;

  /// View sessions open on new (PAID) orders too, as the API does since shops check a new order's files before
  /// accepting it; false is an API from before that.
  bool viewsNewOrders = true;
  final List<Json> items;
  final log = <String>[];
  final authorizations = <String>[];
  final _sessions = <String, DateTime>{};
  final _failures = <String, List<ResponseBody Function()>>{};
  int sessionsOpened = 0, contentServed = 0;

  void failNext(String route, int status, String code, String message, {String? retryAfter, int times = 1}) {
    for (var i = 0; i < times; i++) {
      (_failures[route] ??= []).add(() => _error(status, code, message, retryAfter: retryAfter));
    }
  }

  static ResponseBody _error(int status, String code, String message, {String? retryAfter}) => ResponseBody.fromString(
        jsonEncode({'success': false, 'error': {'code': code, 'message': message}}),
        status,
        headers: {'content-type': ['application/json'], 'retry-after': ?(retryAfter == null ? null : [retryAfter])},
      );

  static ResponseBody _bytes(Uint8List bytes) => ResponseBody(Stream.value(bytes), 200, headers: {
        'content-type': ['application/octet-stream'],
        'cache-control': ['no-store, private'],
      });

  ResponseBody? _forced(String route) {
    final queue = _failures[route];
    return queue == null || queue.isEmpty ? null : queue.removeAt(0)();
  }

  /// The app opens view sessions only: new orders too, unless [viewsNewOrders] is off.
  bool get _printable => const {'ACCEPTED', 'PRINTING'}.contains(orderStatus) || (viewsNewOrders && orderStatus == 'PAID');

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (offline) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    if (timeoutNext) {
      timeoutNext = false;
      throw DioException.receiveTimeout(timeout: const Duration(seconds: 90), requestOptions: options);
    }
    final path = options.path;
    authorizations.add('${options.headers['Authorization'] ?? options.headers['authorization']}');
    final session = RegExp(r'^/vendor/orders/([^/]+)/print-session$').firstMatch(path);
    final content = RegExp(r'^/print/sessions/([^/]+)/items/([^/]+)/content$').firstMatch(path);
    final file = RegExp(r'^/files/([^/]+)$').firstMatch(path);
    if (options.method == 'POST' && session != null) {
      log.add('POST $path ${jsonEncode(options.data)}');
      if (!printSessions) return _error(404, 'HTTP_404', 'Cannot POST /v1/api$path');
      final forced = _forced('session');
      if (forced != null) return forced;
      if (!_printable) return _error(409, 'ORDER_NOT_PRINTABLE', orderStatus == 'PAID' ? 'Accept this order before printing it' : 'This order is $orderStatus: printing is finished');
      final id = 'sess-${++sessionsOpened}';
      final expires = now.add(const Duration(minutes: 15));
      _sessions[id] = expires;
      return ResponseBody.fromString(
        jsonEncode({
          'success': true,
          'data': {
            'session_id': id,
            'expires_at': expires.toUtc().toIso8601String(),
            'mode': 'view',
            'order': {'id': session.group(1), 'ref': '#C8FB89', 'status': orderStatus, 'service_type': 'NORMAL_PRINT'},
            'settings': {'render_dpi': 200},
            'items': items,
            'assembly': <Json>[],
            'progress': {'batches': 0, 'printed': 0, 'all_printed': false},
          },
        }),
        201,
        headers: {'content-type': ['application/json']},
      );
    }
    if (options.method == 'GET' && content != null) {
      log.add('GET $path');
      final forced = _forced('content');
      if (forced != null) return forced;
      final expires = _sessions[content.group(1)];
      if (expires == null || !now.isBefore(expires)) return _error(404, 'PRINT_SESSION_NOT_FOUND', "This print session has ended. Open the order's Print view again.");
      if (!_printable) return _error(409, 'ORDER_NOT_PRINTABLE', 'This order is $orderStatus: printing is finished');
      final id = content.group(2);
      final item = items.where((entry) => entry['order_item_id'] == id).firstOrNull;
      if (item == null) return _error(404, 'HTTP_404', 'This item is not part of the print session');
      if (asBool(asJson(item['file'])['sealed']) == true) return _error(409, 'SEALED_DOCUMENT', 'Legal documents are end-to-end encrypted');
      final code = asString(asJson(item['content'])['code']);
      if (code == 'FILE_EXPIRED') return _error(410, 'FILE_EXPIRED', "The customer's file has expired");
      if (code == 'NEEDS_PDF') return _error(409, 'NEEDS_PDF', "Word files can't be printed from PrintBot yet.");
      contentServed++;
      return _bytes(switch (id) { 'i-img' => _imgBytes, 'i-docx' => _docxPdfBytes, _ => _pdfBytes });
    }
    if (options.method == 'GET' && file != null) {
      log.add('GET $path');
      final forced = _forced('file');
      if (forced != null) return forced;
      if (printSessions) return _error(403, 'PRINT_FROM_PRINT_VIEW', 'Shops open files from the Print view');
      return _bytes(file.group(1) == 'f-img' ? _imgBytes : _pdfBytes);
    }
    return _error(404, 'HTTP_404', 'Cannot ${options.method} /v1/api$path');
  }

  @override
  void close({bool force = false}) {}
}

class _Setup {
  _Setup({Json? docx, Duration phoneAhead = Duration.zero}) : server = _PrintServer(now: DateTime.utc(2026, 12, 23, 10), docx: docx) {
    phone = server.now.add(phoneAhead);
    files = ShopFiles(VendorApi(ApiClient(tokens: TokenStore(), session: _Hooks(), adapter: server)), clock: () => phone);
  }

  final _PrintServer server;
  late DateTime phone;
  late final ShopFiles files;

  /// Time passes on both clocks.
  void advance(Duration by) {
    phone = phone.add(by);
    server.now = server.now.add(by);
  }

  Future<ShopFileProblem> expectProblem(String fileId, ShopFileIssue issue, {Json? orderItem}) async {
    try {
      await files.open(orderId: 'o1', fileId: fileId, orderItem: orderItem);
    } on ShopFileProblem catch (problem) {
      expect(problem.issue, issue, reason: '$fileId: $problem');
      return problem;
    }
    fail('$fileId opened, expected ${issue.name}');
  }
}

// ---------------------------------------------------------------------------------------------------------------

class _ShopSession extends SessionController {
  @override
  SessionState build() => const SessionState(
        status: SessionStatus.signedIn,
        accessToken: 'token',
        role: Role.vendor,
        user: {
          'id': 'u1',
          'first_name': 'Ravi',
          'vendor': {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'status': 'approved', 'is_open': 1, 'settlement_period': 7},
        },
      );

  @override
  Future<void> refreshProfile() async {}
}

/// Stands in for the WebView: says what it would draw, then that it's on screen (or, once, that it failed).
class _StubView extends StatefulWidget {
  const _StubView({super.key, required this.file, required this.onReady, required this.onError});
  final ShopFile file;
  final VoidCallback onReady;
  final ValueChanged<String> onError;
  static bool failFirst = false;

  @override
  State<_StubView> createState() => _StubViewState();
}

class _StubViewState extends State<_StubView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_StubView.failFirst) {
        _StubView.failFirst = false;
        widget.onError('pdf.js failed to load');
      } else {
        widget.onReady();
      }
    });
  }

  @override
  Widget build(BuildContext context) => Center(child: Text('${widget.file.format} · ${widget.file.bytes.length} bytes'));
}

Future<void> _pumpScreen(WidgetTester tester, _Setup t, String fileId, {Brightness brightness = Brightness.light, String orderStatus = 'ACCEPTED', double textScale = 1}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: '/order-file/$fileId?orderId=o1', routes: [
    GoRoute(path: '/order-file/:id', builder: (_, s) => OrderFileScreen(itemId: s.pathParameters['id']!, orderId: s.uri.queryParameters['orderId'] ?? '')),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_ShopSession.new),
      vendorOrderProvider.overrideWith((ref, id) async => {'id': id, 'status': orderStatus, 'items': _orderItems}),
      shopFilesProvider.overrideWithValue(t.files),
      shopFileRendererProvider.overrideWithValue((file, {required key, required background, required onReady, required onError}) => _StubView(key: key, file: file, onReady: onReady, onError: onError)),
    ],
    child: MaterialApp.router(theme: buildTheme(brightness), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

Future<void> _guidelines(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
}
