/// How a shop opens a customer's file on the phone: through a print session in **view** mode (backend
/// docs/printing-api.md "Print sessions"; docs/rust-plan.md §4.6 and §4.10). The Rust API refuses `GET /files/:id` to
/// shops (403 `PRINT_FROM_PRINT_VIEW`): a shop reaches content only through `POST /vendor/orders/:id/print-session`
/// (15 minutes, the shop's own order while it is new (PAID: the shop checks the files before accepting or rejecting
/// it), ACCEPTED or PRINTING) and `GET /print/sessions/:sid/items/:item/content` (bearer token, `no-store`, no file
/// name).
///
/// The bytes stay in memory: nothing is written to the phone, nothing can be shared, saved or opened in another app.
/// Printing itself happens in the web app on the shop computer.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import 'vendor_api.dart';

/// How the phone can show an order item's file with `GET /files/:id` (the API before print sessions; expoPrintbotApp
/// components/vendor/orderFiles.ts): PDFs and photos. Null for Word files and legal documents.
String? viewableKind(Json item) {
  if (asBool(item['sealed']) == true || asString(item['file_id']) == null) return null;
  if (item['type'] != 'document') return 'image';
  return RegExp(r'\.pdf$', caseSensitive: false).hasMatch(asString(item['original_name']) ?? '') ? 'pdf' : null;
}

/// Statuses in which the API serves a shop its order's files through a view session: a new order (PAID, so the shop can
/// check the files before accepting or rejecting it), ACCEPTED or PRINTING; else 409 `ORDER_NOT_PRINTABLE`. (An API
/// from before view sessions on new orders refuses PAID too: the file screen then says to accept the order first.)
bool shopCanOpenFiles(Object? status) => const {'PAID', 'ACCEPTED', 'PRINTING'}.contains('${status ?? ''}'.toUpperCase());

/// One item of a view session (`items[]`): which file it is and whether its content can be fetched.
class ViewSessionItem {
  const ViewSessionItem({
    required this.orderItemId,
    this.fileId,
    this.fileKind,
    this.label,
    this.sealed = false,
    this.available = false,
    this.format,
    this.pageCount,
    this.convertedFrom,
    this.code,
    this.message,
  });

  factory ViewSessionItem.fromJson(Json json) {
    final file = asJson(json['file']);
    final content = asJson(json['content']);
    return ViewSessionItem(
      orderItemId: asString(json['order_item_id']) ?? '',
      fileId: asString(file['id']),
      fileKind: asString(file['kind']),
      label: asString(json['label']),
      sealed: asBool(file['sealed']) == true,
      available: asBool(content['available']) == true,
      format: asString(content['format']),
      pageCount: asInt(content['page_count']) ?? asInt(file['page_count']),
      convertedFrom: asString(content['converted_from']),
      code: asString(content['code']),
      message: asString(content['message']),
    );
  }

  final String orderItemId;
  final String? fileId, fileKind, label, format, convertedFrom, code, message;
  final bool sealed, available;
  final int? pageCount;

  /// How the content is drawn: `pdf` (a Word file comes as its converted PDF) or `image`.
  String get viewFormat => format ?? (fileKind == 'image' ? 'image' : 'pdf');
}

/// `POST /vendor/orders/:id/print-session` with `{mode: "view"}`: content can be fetched, nothing can be marked
/// printed.
class ViewSession {
  const ViewSession({required this.id, required this.orderId, required this.usableUntil, required this.items, this.orderStatus});

  /// [openedAt] is the phone's time when the session was asked for. The server's `expires_at` is on the server's clock,
  /// so the session counts as ending at whichever comes first: [lifetime] after [openedAt] or `expires_at` (a phone
  /// clock that runs ahead only makes the app open sessions sooner; one that runs behind is caught by the server's
  /// `PRINT_SESSION_NOT_FOUND`, after which the session is opened again).
  factory ViewSession.fromJson(String orderId, Json json, {required DateTime openedAt}) {
    final local = openedAt.toUtc().add(lifetime);
    final server = DateTime.tryParse(asString(json['expires_at']) ?? '')?.toUtc();
    return ViewSession(
      id: asString(json['session_id']) ?? '',
      orderId: orderId,
      usableUntil: (server != null && server.isBefore(local) ? server : local).subtract(margin),
      orderStatus: asString(asJson(json['order'])['status']),
      items: asJsonList(json['items']).map(ViewSessionItem.fromJson).toList(),
    );
  }

  /// Sessions last 15 minutes (`print:session:{id}` in Redis).
  static const lifetime = Duration(minutes: 15);

  /// Left over for the request itself and the clocks: a session with less than this left is opened again.
  static const margin = Duration(minutes: 1);

  final String id, orderId;
  final DateTime usableUntil;
  final String? orderStatus;
  final List<ViewSessionItem> items;

  bool usableAt(DateTime now) => now.toUtc().isBefore(usableUntil);

  /// The item for a file: by its order item id when known, else by the file id.
  ViewSessionItem? itemFor({required String fileId, String? orderItemId}) {
    if (orderItemId != null) {
      for (final item in items) {
        if (item.orderItemId == orderItemId) return item;
      }
    }
    for (final item in items) {
      if (item.fileId == fileId) return item;
    }
    return null;
  }
}

/// A file ready to draw: its bytes (in memory only) and how to draw them.
class ShopFile {
  const ShopFile({required this.bytes, required this.format, this.pageCount, this.convertedFrom});
  final Uint8List bytes;

  /// `pdf` or `image`.
  final String format;
  final int? pageCount;

  /// `docx` when a Word file is shown as the PDF the server made from it.
  final String? convertedFrom;
}

/// Why a file can't be shown. Each has its own wording on the file screen (order_file.dart `shopFileProblemCopy`).
enum ShopFileIssue {
  /// `ORDER_NOT_PRINTABLE`: past printing (READY, COMPLETED…) or cancelled; or not accepted yet (PAID) on an API from
  /// before view sessions on new orders.
  notPrintable,

  /// `SEALED_DOCUMENT`: an end-to-end encrypted legal document; the server can't read it.
  sealed,

  /// `NEEDS_PDF`: Word files aren't converted on this server.
  needsPdf,

  /// `CONVERSION_FAILED`: the Word file couldn't be converted.
  conversionFailed,

  /// `CONVERSION_BUSY`: the converter is busy; try again shortly.
  conversionBusy,

  /// A Word file on an API without print sessions (it can't be shown on the phone at all there).
  wordFile,

  /// `FILE_EXPIRED` (410), or the old API's 403 `File expired`: deleted after 24 hours.
  fileExpired,

  /// 429 (`print-session` 120 an hour, `print-content` 600 an hour).
  rateLimited,

  /// No connection.
  offline,

  /// No answer in time.
  slow,

  /// 403: the shop isn't approved (or the account can't open shop files).
  notApproved,

  /// 404: not this shop's order, no shop profile, or the file isn't on the order.
  notFound,

  /// Anything else (5xx, an unreadable answer, the viewer failing).
  failed,
}

class ShopFileProblem implements Exception {
  const ShopFileProblem(this.issue, {this.retryAfterSeconds, this.serverMessage});

  /// What an API error means for opening a file.
  factory ShopFileProblem.fromApiError(ApiError error) {
    final issue = switch (error.reason) {
      'ORDER_NOT_PRINTABLE' => ShopFileIssue.notPrintable,
      'SEALED_DOCUMENT' => ShopFileIssue.sealed,
      'NEEDS_PDF' => ShopFileIssue.needsPdf,
      'CONVERSION_FAILED' => ShopFileIssue.conversionFailed,
      'CONVERSION_BUSY' => ShopFileIssue.conversionBusy,
      'FILE_EXPIRED' => ShopFileIssue.fileExpired,
      // Ended twice in a row (opened again once already): worth another try.
      'PRINT_SESSION_NOT_FOUND' => ShopFileIssue.failed,
      _ => switch (error.code) {
          'NETWORK_ERROR' => ShopFileIssue.offline,
          'TIMEOUT' => ShopFileIssue.slow,
          'HTTP_429' => ShopFileIssue.rateLimited,
          'HTTP_410' => ShopFileIssue.fileExpired,
          'HTTP_403' when error.message.toLowerCase().contains('expired') => ShopFileIssue.fileExpired,
          'HTTP_403' when error.reason == null => ShopFileIssue.notApproved,
          'HTTP_404' => ShopFileIssue.notFound,
          _ => ShopFileIssue.failed,
        },
    };
    return ShopFileProblem(issue, retryAfterSeconds: error.retryAfterSeconds, serverMessage: error.message);
  }

  /// An item the session says can't be fetched (`content.available: false` with its `code`).
  factory ShopFileProblem.fromContentCode(String? code, String? message) => ShopFileProblem(
        switch (code) {
          'SEALED_DOCUMENT' => ShopFileIssue.sealed,
          'NEEDS_PDF' => ShopFileIssue.needsPdf,
          'CONVERSION_FAILED' => ShopFileIssue.conversionFailed,
          'CONVERSION_BUSY' => ShopFileIssue.conversionBusy,
          'FILE_EXPIRED' => ShopFileIssue.fileExpired,
          _ => ShopFileIssue.failed,
        },
        serverMessage: message,
      );

  final ShopFileIssue issue;
  final int? retryAfterSeconds;
  final String? serverMessage;

  @override
  String toString() => 'ShopFileProblem(${issue.name}${serverMessage != null ? ': $serverMessage' : ''})';
}

/// The API answered `Cannot POST …/print-session`: an API without print sessions (Node, before the printing routes
/// are switched on). There shops still read files with `GET /files/:id`.
bool _noPrintSessions(ApiError error) => error.status == 404 && error.reason == null && error.message.startsWith('Cannot POST ');

/// Opens the shop's files through view sessions: one session per order, used for every file of it while it has more
/// than a minute left (so moving between an order's files doesn't open a session each time), and opened again —
/// without the shop noticing — when it has run out or the server no longer knows it.
class ShopFiles {
  ShopFiles(this._api, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final VendorApi _api;
  final DateTime Function() _clock;
  final _sessions = <String, ViewSession>{};
  final _opening = <String, Future<ViewSession>>{};

  /// The order's view session: the open one while it has time left, else a new one (one request for callers that ask
  /// at the same time). [renew] always opens a new one.
  Future<ViewSession> session(String orderId, {bool renew = false}) {
    if (!renew) {
      final current = _sessions[orderId];
      if (current != null && current.usableAt(_clock())) return Future.value(current);
      final pending = _opening[orderId];
      if (pending != null) return pending;
    }
    _sessions.remove(orderId);
    final opening = _open(orderId);
    _opening[orderId] = opening;
    opening.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_opening[orderId], opening)) _opening.remove(orderId);
    });
    return opening;
  }

  Future<ViewSession> _open(String orderId) async {
    final openedAt = _clock();
    final session = ViewSession.fromJson(orderId, await _api.openViewSession(orderId), openedAt: openedAt);
    _sessions[orderId] = session;
    return session;
  }

  /// Forgets the order's session (the order moved on, or the shop signed out).
  void forget(String orderId) => _sessions.remove(orderId);

  /// The bytes of the file [fileId] on order [orderId]. [orderItem] is the order's item (`GET /orders/:id` `items[]`),
  /// when known: it picks the session item by id and says how to draw the file on an API without print sessions.
  /// Throws [ShopFileProblem].
  Future<ShopFile> open({required String orderId, required String fileId, Json? orderItem}) async {
    final orderItemId = asString(orderItem?['id']);
    final before = _sessions[orderId];
    ViewSession session;
    try {
      session = await this.session(orderId);
    } on ApiError catch (error) {
      if (_noPrintSessions(error)) return _openWithoutSession(fileId, orderItem);
      if (error.reason == 'ORDER_NOT_PRINTABLE') forget(orderId);
      throw ShopFileProblem.fromApiError(error);
    }
    final reused = identical(session, before);
    var renewed = false;
    Future<ViewSession> renew() async {
      renewed = true;
      try {
        return await this.session(orderId, renew: true);
      } on ApiError catch (error) {
        if (error.reason == 'ORDER_NOT_PRINTABLE') forget(orderId);
        throw ShopFileProblem.fromApiError(error);
      }
    }

    while (true) {
      final item = session.itemFor(fileId: fileId, orderItemId: orderItemId);
      if (item == null) throw const ShopFileProblem(ShopFileIssue.notFound);
      if (item.sealed) throw ShopFileProblem.fromContentCode('SEALED_DOCUMENT', item.message);
      // A busy converter is worth asking again: the content route converts the Word file itself.
      if (!item.available && item.code != 'CONVERSION_BUSY') {
        // What an earlier session said about a Word file may be out of date (conversion switched on since, or a failed
        // conversion worth another go): ask a new session, once.
        if (reused && !renewed && const {'NEEDS_PDF', 'CONVERSION_FAILED'}.contains(item.code)) {
          session = await renew();
          continue;
        }
        throw ShopFileProblem.fromContentCode(item.code, item.message);
      }
      try {
        final bytes = await _api.viewSessionContent(session.id, item.orderItemId);
        return ShopFile(bytes: bytes, format: item.viewFormat, pageCount: item.pageCount, convertedFrom: item.convertedFrom);
      } on ApiError catch (error) {
        // The session ran out (or Redis lost it) between opening and fetching: open a new one, once.
        if (error.reason == 'PRINT_SESSION_NOT_FOUND' && !renewed) {
          session = await renew();
          continue;
        }
        if (error.reason == 'PRINT_SESSION_NOT_FOUND' || error.reason == 'ORDER_NOT_PRINTABLE') forget(orderId);
        throw ShopFileProblem.fromApiError(error);
      }
    }
  }

  /// Before the printing routes are on: `GET /files/:id`, PDFs and photos only.
  Future<ShopFile> _openWithoutSession(String fileId, Json? orderItem) async {
    if (orderItem == null) throw const ShopFileProblem(ShopFileIssue.failed);
    if (asBool(orderItem['sealed']) == true) throw const ShopFileProblem(ShopFileIssue.sealed);
    final kind = viewableKind(orderItem);
    if (kind == null) throw const ShopFileProblem(ShopFileIssue.wordFile);
    try {
      return ShopFile(bytes: await _api.fileBytes(fileId), format: kind, pageCount: asInt(orderItem['page_count']));
    } on ApiError catch (error) {
      throw ShopFileProblem.fromApiError(error);
    }
  }
}

/// One per signed-in shop: sign-out drops every live provider (features/session_cleanup.dart), sessions included.
final shopFilesProvider = Provider<ShopFiles>((ref) => ShopFiles(ref.watch(vendorApiProvider)));
