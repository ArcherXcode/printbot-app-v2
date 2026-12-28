import '../core/api/json.dart';
import '../features/checkout/rules.dart' show formatShopTime;

/// Service types, as the API names them (expoPrintbotApp lib/assetHooksApis/cataloge/api.ts `ServiceType`).
enum ServiceType {
  normalPrint('NORMAL_PRINT', 'Documents', 'PDF or Word, black & white or colour'),
  passportPhotos('PASSPORT_PHOTOS', 'Photos', 'Passport & prints'),
  hardBinding('HARD_BINDING', 'Hard binding', 'Thesis & reports'),
  architectural('ARCHITECTURAL_DESIGN_PRINT', 'Large format', 'A0 – A3 plans'),
  stationery('STATIONERY_ITEMS', 'Stationery', 'Files, pens & more'),
  legal('LEGAL_DOCUMENTS', 'Legal documents', 'Agreements and affidavits');

  const ServiceType(this.api, this.label, this.subtitle);
  final String api, label, subtitle;

  static ServiceType? fromApi(Object? value) {
    for (final type in values) {
      if (type.api == value) return type;
    }
    return null;
  }
}

class Vendor {
  Vendor(this.json);
  final Json json;

  String get id => json['id'] as String;
  String get name => asString(json['business_legal_name']) ?? 'Print shop';
  String? get address => [json['address_line_1'], json['address_line_2'], json['city']].whereType<String>().where((s) => s.isNotEmpty).join(', ');
  /// `is_open` is the shop's own switch; `is_open_now` also checks opening hours (IST). A missing value counts as
  /// open, as in the Expo app's `vendorOpenState`.
  bool get openNow => asBool(json['is_open_now']) ?? switchedOn;
  bool get switchedOn => asBool(json['is_open']) ?? true;

  /// "Open now" · "Closed now" (switched on, outside hours) · "Closed".
  String get openLabel => openNow ? 'Open now' : (switchedOn ? 'Closed now' : 'Closed');
  String? get openingTime => asString(json['opening_time']);
  /// While the shop is closed: when it opens ("9:00 am"). Null when it's open, or switched off (nobody knows then).
  String? get opensAt => !openNow && switchedOn ? formatShopTime(openingTime)?.toLowerCase() : null;
  String? get closingTime => asString(json['closing_time']);
  double? get rating => asDouble(json['rating']);
  int get ratingCount => asInt(json['rating_count']) ?? 0;
  double? get distanceKm => asDouble(json['distance_km']) ?? ((asDouble(json['distance_meters']) ?? -1) >= 0 ? asDouble(json['distance_meters'])! / 1000 : null);
  int get queueLength => asInt(json['queue_length']) ?? 0;
  int? get waitMinutes => asInt(json['estimated_wait_minutes']) ?? asInt(json['avg_turnaround_minutes']);
  String? get phone => asString(json['phone_contact']);
  double? get latitude => asDouble(json['latitude']);
  double? get longitude => asDouble(json['longitude']);
  String? get offerLabel =>
      asString(asJson(json['offer'])['summary']) ?? asString(asJson(json['offer'])['label']) ?? asString(asJson(json['offer'])['code']);
}

class CatalogService {
  CatalogService(this.json);
  final Json json;

  ServiceType? get type => ServiceType.fromApi(json['service_type']);
  String get label => asString(json['label']) ?? type?.label ?? 'Service';
  String? get description => asString(json['description']);
  List<String> get accepts => (json['accepts'] as List?)?.whereType<String>().toList() ?? const [];
  List<String> get paperSizes => (json['paper_sizes'] as List?)?.whereType<String>().toList() ?? const [];
  bool get allowsBinding => asBool(json['allows_binding']) ?? false;
  bool get allowsPaperType => asBool(json['allows_paper_type']) ?? false;
  bool get acceptsDocuments => accepts.contains('document');
  bool get acceptsImages => accepts.contains('image');
}

class PaperSize {
  PaperSize(Json json)
      : key = json['key'] as String,
        label = asString(json['label']) ?? json['key'] as String,
        bwPrice = asDouble(json['bw_price']),
        colorPrice = asDouble(json['color_price']);
  final String key, label;
  final double? bwPrice, colorPrice;
}

class PricedOption {
  PricedOption(Json json, String priceKey)
      : key = json['key'] as String,
        label = asString(json['label']) ?? json['key'] as String,
        price = asDouble(json[priceKey]) ?? 0,
        extra = asDouble(json['golden_border_price']),
        perCopy = asInt(json['photos_per_copy']);
  final String key, label;
  final double price;
  final double? extra;
  final int? perCopy;
}

class Catalog {
  Catalog(Json json)
      : services = asJsonList(json['services']).map(CatalogService.new).toList(),
        paperSizes = asJsonList(asJson(json['options'])['paper_sizes']).map(PaperSize.new).toList(),
        paperTypes = asJsonList(asJson(json['options'])['paper_types']).map((j) => PricedOption(j, 'price_per_page')).toList(),
        bindings = asJsonList(asJson(json['options'])['bindings']).map((j) => PricedOption(j, 'price_per_copy')).toList(),
        photoSizes = asJsonList(asJson(json['options'])['photo_sizes']).map((j) => PricedOption(j, 'price_per_copy')).toList(),
        photoFinishes = asJsonList(asJson(json['options'])['photo_finishes']).map((j) => PricedOption(j, 'price_per_copy')).toList(),
        hardBindingCovers = asJsonList(asJson(json['options'])['hard_binding_covers']).map((j) => PricedOption(j, 'price_per_copy')).toList(),
        stationeryItems = asJsonList(json['stationery_items']);

  final List<CatalogService> services;
  final List<PaperSize> paperSizes;
  final List<PricedOption> paperTypes, bindings, photoSizes, photoFinishes;

  /// Hard-binding cover colours (`golden_border_price` is on each option's json).
  final List<PricedOption> hardBindingCovers;

  /// The shop's stationery for sale: `{id, name, category, unit_price, stock_qty, photo_url}`.
  final List<Json> stationeryItems;

  /// The lowest per-page price a shop offers, for "from ₹2/page".
  double? get fromPrice {
    final prices = paperSizes.expand((s) => [s.bwPrice, s.colorPrice]).whereType<double>().where((p) => p > 0);
    return prices.isEmpty ? null : prices.reduce((a, b) => a < b ? a : b);
  }
}

/// A file uploaded for this checkout (`POST /files/upload`).
/// `POST /files/upload` (contract v2 §2): what the server stored. `page_count` is what pricing uses; `preview_url` (a
/// PDF's pages) and `expires_at` (when an unused upload is deleted) come with it. Kept in the checkout draft as JSON.
class UploadedInfo {
  const UploadedInfo({
    required this.fileId,
    required this.fileType,
    required this.mimeType,
    required this.originalName,
    required this.size,
    required this.pageCount,
    required this.previewUrl,
    this.expiresAt,
  });

  factory UploadedInfo.fromJson(Json json) => UploadedInfo(
        fileId: asString(json['file_id']) ?? '',
        fileType: asString(json['file_type']) ?? '',
        mimeType: asString(json['mime_type']) ?? '',
        originalName: asString(json['original_name']) ?? '',
        size: asInt(json['size']) ?? 0,
        pageCount: asInt(json['page_count']) ?? 0,
        previewUrl: asString(json['preview_url']) ?? '',
        expiresAt: asString(json['expires_at']),
      );

  /// "pdf" | "docx" | "image".
  final String fileId, fileType, mimeType, originalName, previewUrl;
  final int size, pageCount;
  final String? expiresAt;

  Json toJson() => {
        'file_id': fileId,
        'file_type': fileType,
        'mime_type': mimeType,
        'original_name': originalName,
        'size': size,
        'page_count': pageCount,
        'preview_url': previewUrl,
        'expires_at': expiresAt,
      };
}

/// Print settings for one file (`CheckoutFileSettings`).
class FileSettings {
  FileSettings({
    this.pageSize = 'A4',
    this.color = 'bw',
    this.copies = 1,
    this.sides = 'single',
    this.bindingType,
    this.paperType,
    this.photoSize,
    this.photoFinish,
    this.pageSelection = 'all',
  });

  String pageSize, color, sides;

  /// "all" or a list like "1-3,5" (page_selection.dart checks it against the file's page count).
  String pageSelection;
  int copies;
  String? bindingType, paperType, photoSize, photoFinish;

  Json toJson({required bool image}) => image
      ? {
          if (photoSize != null) 'photo_size': photoSize,
          if (photoFinish != null) 'photo_finish': photoFinish,
          'copies': copies,
        }
      : {
          'page_size': pageSize,
          'color': color,
          'copies': copies,
          'page_selection': pageSelection,
          'sides': sides,
          if (bindingType != null) 'binding_type': bindingType,
          if (paperType != null) 'paper_type': paperType,
        };
}

class QuoteLine {
  QuoteLine(Json json)
      : fileId = asString(json['file_id']) ?? '',
        name = asString(json['original_name']) ?? (json['type'] == 'image' ? 'Photo' : 'Document'),
        pages = asInt(json['pages']) ?? 0,
        copies = asInt(json['copies']) ?? 1,
        amount = asDouble(json['amount']) ?? 0,
        settings = asJson(json['settings']);
  final String fileId, name;
  final int pages, copies;
  final double amount;

  /// The settings as the server priced them.
  final Json settings;
}

class Quote {
  Quote(this.json)
      : total = asDouble(json['total_amount']) ?? 0,
        subtotal = asDouble(json['subtotal']),
        discount = asDouble(json['discount']) ?? 0,
        gstIncluded = asDouble(json['gst_included']),
        lines = asJsonList(json['lines']).map(QuoteLine.new).toList(),
        coupon = json['coupon'] is Map ? AppliedCoupon(asJson(json['coupon'])) : null,
        couponError = asString(asJson(json['coupon_error'])['message']),
        offers = asJsonList(json['offers']).map(Offer.new).toList();
  final Json json;
  final double total, discount;
  final double? subtotal, gstIncluded;
  final List<QuoteLine> lines;

  /// The coupon this quote applied, or why the code asked for doesn't apply (the quote is then without it).
  final AppliedCoupon? coupon;
  final String? couponError;

  /// Listed offers for this order: usable ones first (best first), then those a bigger order unlocks.
  final List<Offer> offers;
}

/// `coupon` on a quote (docs/coupons.md): the code, what it says and what it takes off this order.
class AppliedCoupon {
  AppliedCoupon(Json json)
      : code = asString(json['code']) ?? '',
        summary = asString(json['summary']) ?? '',
        discount = asDouble(json['discount']) ?? 0;
  final String code, summary;
  final double discount;
}

class Offer {
  Offer(Json json)
      : code = asString(json['code']) ?? '',
        summary = asString(json['summary']) ?? '',
        eligible = asBool(json['eligible']) ?? false,
        reason = asString(json['reason']),
        discount = asDouble(json['discount']) ?? 0;
  final String code, summary;
  final bool eligible;

  /// What a bigger order needs, for an offer that doesn't apply yet.
  final String? reason;
  final double discount;
}

/// Codes are letters and digits; customers may type them in any case, with spaces (the Expo app's cleanCouponCode).
String cleanCouponCode(String text) => text.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

/// `POST /payments/create`: what Razorpay Checkout needs.
class PaymentIntent {
  PaymentIntent(Json json)
      : paymentId = asString(json['payment_id']) ?? '',
        razorpayOrderId = asString(json['razorpay_order_id']) ?? '',
        amount = asDouble(json['amount']) ?? 0,
        amountPaise = asInt(json['amount_paise']) ?? 0,
        currency = asString(json['currency']) ?? 'INR',
        keyId = asString(json['key_id']) ?? '',
        status = asString(json['status']),
        orderId = asString(json['order_id']),
        description = asString(json['description']),
        prefill = asJson(json['prefill']),
        json = json;
  final String paymentId, razorpayOrderId, currency, keyId;
  final double amount;
  final int amountPaise;

  /// What Razorpay Checkout shows under the shop's name, as the server sent it (null without one: the caller words it).
  final String? description;
  final String? status, orderId;
  final Json prefill;

  /// The whole answer.
  final Json json;
}

enum OrderStatus {
  paid('PAID'),
  accepted('ACCEPTED'),
  printing('PRINTING'),
  ready('READY'),
  completed('COMPLETED'),
  refundPending('REFUND_PENDING'),
  refunded('REFUNDED'),
  expired('EXPIRED'),
  rejected('REJECTED'),
  uncollected('UNCOLLECTED'),
  unknown('');

  const OrderStatus(this.api);
  final String api;

  static OrderStatus from(Object? value) =>
      values.firstWhere((s) => s.api == '$value'.toUpperCase(), orElse: () => OrderStatus.unknown);

  bool get active => this == paid || this == accepted || this == printing || this == ready;
  bool get cancelled => this == refundPending || this == refunded || this == expired || this == rejected;

  /// Customer wording, as in the Expo app's lib/orders/status.ts.
  String get label => switch (this) {
        paid => 'Waiting for the shop',
        accepted => 'Accepted',
        printing => 'Printing',
        ready => 'Ready to collect',
        completed => 'Collected',
        refundPending => 'Refund on the way',
        refunded => 'Refunded',
        expired => 'Expired',
        rejected => 'Rejected by the shop',
        uncollected => 'Not collected',
        unknown => 'Order',
      };
}

class OrderSummary {
  OrderSummary(this.json);
  final Json json;

  String get id => json['id'] as String;
  OrderStatus get status => OrderStatus.from(json['status']);
  double get total => asDouble(json['total_price']) ?? 0;
  String get vendorName => asString(json['vendor_name']) ?? 'Print shop';
  ServiceType? get service => ServiceType.fromApi(json['service_type']);
  DateTime? get createdAt => asDate(json['created_at']);
  int get itemCount => asInt(json['item_count']) ?? 0;
}

class OrderDetail {
  OrderDetail(this.json);
  final Json json;

  String get id => json['id'] as String;
  OrderStatus get status => OrderStatus.from(json['status']);
  double get total => asDouble(json['total_price']) ?? 0;
  double get discount => asDouble(json['discount']) ?? 0;
  double? get gstIncluded => asDouble(json['gst_included']);
  ServiceType? get service => ServiceType.fromApi(json['service_type']);
  Vendor? get vendor => json['vendor'] is Map ? Vendor(asJson(json['vendor'])) : null;
  DateTime? get createdAt => asDate(json['created_at']);
  DateTime? get acceptedAt => asDate(json['accepted_at']);
  DateTime? get printingAt => asDate(json['printing_at']);
  DateTime? get readyAt => asDate(json['ready_at']);
  DateTime? get completedAt => asDate(json['completed_at']);
  DateTime? get pickupClosesAt => asDate(json['pickup_closes_at']);
  String? get pickupCode => asString(json['pickup_otp']);
  String? get cancellationReason => asString(json['cancellation_reason']);
  Json get queue => asJson(json['queue']);
  int? get ordersAhead => asInt(queue['orders_ahead']);
  int? get waitMinutes => asInt(queue['estimated_wait_minutes']);
  List<Json> get items => asJsonList(json['items']);
  List<Json> get stationery => asJsonList(json['stationery_items']);
  Json get refund => asJson(json['refund']);
  double? get subtotal => asDouble(json['subtotal']);
  AppliedCoupon? get coupon => json['coupon'] is Map ? AppliedCoupon(asJson(json['coupon'])) : null;

  /// The customer's rating of the shop (COMPLETED orders, once), and whether they can still give one.
  int? get rating => asInt(asJson(json['review'])['rating']);
  String? get reviewComment => asString(asJson(json['review'])['comment']);
  bool get canReview => asBool(json['can_review']) ?? false;

  /// GST documents for this order: the tax invoice once collected, a credit note after a refund (docs/invoices.md).
  List<OrderInvoice> get invoices => asJsonList(json['invoices']).map(OrderInvoice.new).toList();
}

class OrderInvoice {
  OrderInvoice(Json json)
      : id = asString(json['id']) ?? '',
        kind = asString(json['kind']) ?? '',
        number = asString(json['number']) ?? '',
        issuedAt = asDate(json['issued_at']),
        total = asDouble(json['total']);
  final String id, kind, number;
  final DateTime? issuedAt;
  final double? total;

  bool get isCredit => kind.endsWith('_credit');

  String get label => switch (kind) {
        'sale' => 'Tax invoice',
        'sale_credit' => 'Credit note',
        'fees' => 'Fees invoice',
        'fees_credit' => 'Fees credit note',
        _ => 'GST document',
      };
}
