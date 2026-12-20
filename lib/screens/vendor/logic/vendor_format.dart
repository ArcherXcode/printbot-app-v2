/// The formats and order rules the shop screens use, all shared now: core formats (expoPrintbotApp lib/format.ts),
/// page ranges and item settings (lib/data), and the shop-hours and service names of lib/checkout/vendorFormat.ts and
/// rules.ts. The status icon and the 24 h deadline come with the kit (lib/ui, lib/data/status.dart).
library;

export '../../../core/format.dart';
export '../../../data/order_items.dart';
export '../../../data/page_selection.dart';
export '../../../features/checkout/rules.dart' show formatShopTime, isWithinShopHours, serviceFallbackLabels, serviceLabel, shopOpensAt, toBool;
