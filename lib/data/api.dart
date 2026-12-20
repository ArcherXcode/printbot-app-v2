import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http_parser/http_parser.dart';
import 'package:cross_file/cross_file.dart';

import '../core/api/api_client.dart';
import '../core/api/json.dart';
import '../core/config.dart';
import '../core/auth/session.dart';
import 'models.dart';

/// The endpoints the app uses (contract: nestPrintbotBackend/docs/api-contract-v2.md).
class PrintBotApi {
  PrintBotApi(this._client);
  final ApiClient _client;

  // ---- discovery (§1) ----
  Future<PageOf<Vendor>> vendors({
    required double lat,
    required double lng,
    double radiusKm = 10,
    String? q,
    ServiceType? service,
    String sort = 'nearest',
    int page = 1,
  }) async =>
      PageOf.fromJson(
        await _client.get('/vendors', query: {
          'lat': lat,
          'lng': lng,
          'radius_km': radiusKm,
          'q': q,
          'service': service?.api,
          'sort': sort,
          'page': page,
          'limit': 20,
        }),
        Vendor.new,
      );

  Future<Vendor> vendor(String id, {double? lat, double? lng}) async =>
      Vendor(asJson(await _client.get('/vendors/$id', query: {'lat': lat, 'lng': lng})));

  Future<Catalog> catalog(String vendorId) async => Catalog(asJson(await _client.get('/vendors/$vendorId/catalog')));

  // ---- files (§2) ----
  /// Streams the file, so it works for picker results that are Android `content://` URIs as well as paths.
  /// The answer keeps everything the server sends (`file_type`, `preview_url`, `expires_at`, …).
  Future<UploadedInfo> upload({
    required XFile source,
    required String name,
    required String mimeType,
    void Function(double)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final length = await source.length();
    final file = MultipartFile.fromStream(() => source.openRead(), length, filename: name, contentType: MediaType.parse(mimeType));
    return UploadedInfo.fromJson(asJson(await _client.upload('/files/upload', file, onProgress: onProgress, cancelToken: cancelToken)));
  }

  // ---- quote and checkout (§3) ----
  Future<Quote> quote(String vendorId, Json payload) async =>
      Quote(asJson(await _client.post('/vendors/$vendorId/catalog/quote', payload)));

  Future<PaymentIntent> createPayment(Json payload, String idempotencyKey) async =>
      PaymentIntent(asJson(await _client.post('/payments/create', payload, {'Idempotency-Key': idempotencyKey})));

  /// `{ status: paid | pending | failed | refunded, order_id }`; the server checks the signature and asks Razorpay.
  Future<Json> confirmPayment({required String razorpayOrderId, required String paymentId, required String signature}) async =>
      asJson(await _client.post('/payments/confirm', {
        'razorpay_order_id': razorpayOrderId,
        'razorpay_payment_id': paymentId,
        'razorpay_signature': signature,
      }));

  /// Poll after checkout until `order_id` is set (webhook, confirm and the reconciler all converge).
  Future<Json> checkoutStatus(String razorpayOrderId) async => asJson(await _client.get('/payments/checkout/$razorpayOrderId'));

  // ---- orders (§4) ----
  Future<PageOf<OrderSummary>> orderHistory({String? status, int page = 1}) async => PageOf.fromJson(
        await _client.get('/orders/history', query: {'status': status, 'page': page, 'limit': 20}),
        OrderSummary.new,
      );

  Future<OrderDetail> order(String id) async => OrderDetail(asJson(await _client.get('/orders/$id')));

  /// `POST /orders/:id/review`: COMPLETED orders only, once.
  Future<void> reviewOrder(String id, int rating, {String? comment}) =>
      _client.post('/orders/$id/review', {'rating': rating, if (comment != null && comment.trim().isNotEmpty) 'comment': comment.trim()});

  // ---- invoices (§15) ----
  /// A signed link to the PDF that works without the token for 5 minutes, for the system browser.
  Future<Uri> invoiceLink(String invoiceId) async {
    final data = asJson(await _client.post('/invoices/${Uri.encodeComponent(invoiceId)}/link'));
    return Uri.parse(AppConfig.resolveApiUrl(asString(data['url']) ?? ''));
  }
}

final apiProvider = Provider<PrintBotApi>((ref) => PrintBotApi(ref.watch(apiClientProvider)));
