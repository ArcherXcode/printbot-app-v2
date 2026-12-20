import 'package:flutter/material.dart';

import '../../../features/discovery/shops.dart';
import '../../../ui/ui.dart';

/// One shop on Home (expoPrintbotApp components/home/ShopRow.tsx) — the v4 shop card (§4): initials avatar, name,
/// rating, distance, ready time, open pill, offer.
class ShopRow extends StatelessWidget {
  const ShopRow({super.key, required this.shop, required this.onPressed});
  final ShopRowData shop;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ShopCard(
        name: shop.name,
        address: shop.address,
        isOpen: shop.isOpen,
        closedLabel: shop.opensAt ?? shop.openLabel,
        rating: shop.rating,
        ratingCount: shop.ratingCount,
        distance: shop.distance,
        eta: shop.eta,
        queueLength: shop.queueLength,
        badge: shop.badge,
        offer: shop.offer,
        onPressed: onPressed,
      );
}
