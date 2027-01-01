import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/network_status.dart';
import '../../../features/offline/offline.dart' show refuseOffline;
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../labels/label_printing.dart';
import '../logic/board_logic.dart';
import '../logic/vendor_format.dart';
import '../../../features/orders/common.dart';

/// What an action is called when it has to wait for the connection ("Accepting needs an internet connection").
String offlineActionName(VendorAction action) => switch (action) {
      VendorAction.accept => 'Accepting an order',
      VendorAction.start => 'Starting to print',
      VendorAction.ready => 'Marking it ready',
      VendorAction.verify => 'Handing it over',
    };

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
    // Nothing that changes an order waits for the connection: refused now, with why.
    if (refuseOffline(_container.read(networkStatusProvider), offlineActionName(action))) return;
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
          unawaited(printLabelAfterReady(_container, orderId));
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
