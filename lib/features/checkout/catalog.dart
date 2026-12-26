import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../data/api.dart';
import '../../data/models.dart';

/// `options.paper_sizes[]`: a size this shop prices; a null price means that colour isn't offered.
class PaperSizeOption {
  PaperSizeOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        bwPrice = asDouble(json['bw_price']),
        colorPrice = asDouble(json['color_price']),
        bwDoublePrice = asDouble(json['bw_double_price']),
        colorDoublePrice = asDouble(json['color_double_price']);
  final String key, label;
  final double? bwPrice, colorPrice;

  /// Per sheet printed on both sides; null when the shop charges it as two pages.
  final double? bwDoublePrice, colorDoublePrice;
}

class PaperTypeOption {
  PaperTypeOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        pricePerPage = asDouble(json['price_per_page']) ?? 0;
  final String key, label;
  final double pricePerPage;
}

class BindingOption {
  BindingOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        pricePerCopy = asDouble(json['price_per_copy']) ?? 0;
  final String key, label;
  final double pricePerCopy;
}

class CoverOption {
  CoverOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        pricePerCopy = asDouble(json['price_per_copy']) ?? 0,
        goldenBorderPrice = asDouble(json['golden_border_price']);
  final String key, label;
  final double pricePerCopy;
  final double? goldenBorderPrice;
}

class PhotoSizeOption {
  PhotoSizeOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        photosPerCopy = asInt(json['photos_per_copy']) ?? 1,
        pricePerCopy = asDouble(json['price_per_copy']) ?? 0,
        sizeMm = _sizeMm(json['size_mm']),
        landscape = asBool(json['landscape']);
  final String key, label;
  final int photosPerCopy;

  /// One photo's size in mm, upright, and whether it lies down for a landscape picture; null from older servers.
  final (double, double)? sizeMm;
  final bool? landscape;

  static (double, double)? _sizeMm(Object? json) {
    final map = asJson(json);
    final width = asDouble(map['width']) ?? 0, height = asDouble(map['height']) ?? 0;
    return width > 0 && height > 0 ? (width, height) : null;
  }
  final double pricePerCopy;
}

class PhotoFinishOption {
  PhotoFinishOption(Json json)
      : key = asString(json['key']) ?? '',
        label = asString(json['label']) ?? asString(json['key']) ?? '',
        pricePerCopy = asDouble(json['price_per_copy']) ?? 0;
  final String key, label;
  final double pricePerCopy;
}

class StationeryItem {
  StationeryItem(Json json)
      : id = asString(json['id']) ?? '',
        name = asString(json['name']) ?? 'Item',
        category = asString(json['category']) ?? 'OTHER',
        unitPrice = asDouble(json['unit_price']) ?? 0,
        stockQty = asInt(json['stock_qty']) ?? 0,
        photoUrl = asString(json['photo_url']);
  final String id, name, category;
  final double unitPrice;
  final int stockQty;
  final String? photoUrl;
}

/// `GET /vendors/:vendor_id/catalog` (contract v2 §1; expoPrintbotApp lib/assetHooksApis/cataloge/api.ts
/// `VendorCatalog`): every option the checkout needs, the hard-binding covers and stationery included.
class CheckoutCatalog {
  CheckoutCatalog(this.json)
      : vendorId = asString(json['vendor_id']) ?? '',
        services = asJsonList(json['services']).map(CatalogService.new).toList(),
        paperSizes = asJsonList(asJson(json['options'])['paper_sizes']).map(PaperSizeOption.new).toList(),
        paperTypes = asJsonList(asJson(json['options'])['paper_types']).map(PaperTypeOption.new).toList(),
        bindings = asJsonList(asJson(json['options'])['bindings']).map(BindingOption.new).toList(),
        covers = asJsonList(asJson(json['options'])['hard_binding_covers']).map(CoverOption.new).toList(),
        photoSizes = asJsonList(asJson(json['options'])['photo_sizes']).map(PhotoSizeOption.new).toList(),
        photoFinishes = asJsonList(asJson(json['options'])['photo_finishes']).map(PhotoFinishOption.new).toList(),
        stationeryItems = asJsonList(json['stationery_items']).map(StationeryItem.new).toList(),
        pageOverrides = asBool(asJson(json['features'])['page_overrides']) == true;

  final Json json;
  final String vendorId;
  final List<CatalogService> services;
  final List<PaperSizeOption> paperSizes;
  final List<PaperTypeOption> paperTypes;
  final List<BindingOption> bindings;
  final List<CoverOption> covers;
  final List<PhotoSizeOption> photoSizes;
  final List<PhotoFinishOption> photoFinishes;
  final List<StationeryItem> stationeryItems;

  /// The server can price pages of one file differently (colour or sides for some pages).
  final bool pageOverrides;
}

/// The shop's catalog (expoPrintbotApp `useVendorCatalog`). Errors stay errors (no automatic retry): the screens
/// offer "Try again".
final checkoutCatalogProvider = FutureProvider.autoDispose.family<CheckoutCatalog, String>(
  (ref, vendorId) async => CheckoutCatalog(asJson(await ref.watch(apiClientProvider).get('/vendors/${Uri.encodeComponent(vendorId)}/catalog'))),
  retry: (_, _) => null,
);

/// The shop itself (`GET /vendors/:id`, expoPrintbotApp `useVendorDetail`): open state, address and turnaround.
final checkoutVendorProvider = FutureProvider.autoDispose.family<Vendor, String>(
  (ref, vendorId) => ref.watch(apiProvider).vendor(vendorId),
  retry: (_, _) => null,
);
