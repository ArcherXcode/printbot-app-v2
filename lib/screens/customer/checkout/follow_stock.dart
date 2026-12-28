import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/checkout/catalog.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/quote.dart';
import '../../../ui/ui.dart';

/// Keeps the extras within what the shop has left, and says what changed. Called while building a screen that shows them.
/// A refused price reads the shop's catalog again (something may have sold out since) and looks for expired uploads.
void followStock(BuildContext context, WidgetRef ref, String vendorId, CheckoutCatalog? catalog) {
  ref.listen(draftQuoteProvider.select((quote) => quote.error), (before, error) {
    if (error == null || error == before) return;
    // An upload that ran out of time says so on its card, with a way to send it again.
    ref.read(checkoutProvider.notifier).checkExpired();
    if (ref.read(checkoutProvider).stationery.isNotEmpty) ref.invalidate(checkoutCatalogProvider(vendorId));
  });
  if (catalog == null) return;
  final stationery = ref.watch(checkoutProvider.select((draft) => draft.stationery));
  final left = {for (final item in catalog.stationeryItems) item.id: item.stockQty};
  if (stationery.entries.every((entry) => entry.value <= (left[entry.key] ?? 0))) return;
  final checkout = ref.read(checkoutProvider.notifier);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final changed = checkout.matchStock(catalog);
    if (changed.isEmpty) return;
    final names = changed.where((name) => name.isNotEmpty).join(', ');
    Toasts.info(names.isEmpty ? 'An extra sold out' : 'Fewer left: $names', description: 'We updated your order to what the shop has.');
  });
}
