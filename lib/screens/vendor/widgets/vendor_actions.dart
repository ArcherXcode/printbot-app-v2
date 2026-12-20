import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../logic/board_logic.dart';
import '../logic/vendor_format.dart';
import '../../../features/orders/common.dart';

/// Accept / start / mark ready with haptics and toasts (expoPrintbotApp components/vendor/vendorActions.ts
/// `useVendorActions`). Verify and reject open sheets (handled by callers). [pendingFor] says which order's action is
/// on its way, for the button's spinner. A refused action gets the global error toast with the API's message.
class VendorActions extends ChangeNotifier {
  VendorActions(this._container);
  final ProviderContainer _container;
  final _pending = <String>{};

  bool pendingFor(String orderId) => _pending.contains(orderId);

  Future<void> run(VendorAction action, String orderId) async {
    if (action == VendorAction.verify || _pending.contains(orderId)) return;
    Haptics.tap();
    _pending.add(orderId);
    notifyListeners();
    final api = _container.read(vendorApiProvider);
    final ref = orderRef(orderId);
    try {
      switch (action) {
        case VendorAction.accept:
          await api.accept(orderId);
          Toasts.success('Accepted $ref');
        case VendorAction.start:
          await api.startPrint(orderId);
          Toasts.success('Printing $ref');
        case VendorAction.ready:
          await api.markReady(orderId);
          Toasts.success('$ref is ready. The customer was notified.');
        case VendorAction.verify:
          break;
      }
      invalidateVendorOrder(_container, orderId);
    } catch (error) {
      toastApiError(error);
    } finally {
      _pending.remove(orderId);
      if (hasListeners) notifyListeners();
    }
  }
}
