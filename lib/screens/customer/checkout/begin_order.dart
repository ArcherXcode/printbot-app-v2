import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../features/checkout/catalog.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart';
import '../../../ui/dialogs.dart';

/// Starts (or continues) a draft for [vendor] + [serviceType], asking once before throwing files away (expoPrintbotApp
/// lib/checkout/beginOrder.ts, §1.6 "every destructive action asks once"). The checkout
/// remembers the shop for "Print at … again". Then [onReady] runs; without one, the service's first checkout step opens
/// (Files, Your document, or Options for stationery). Used by Home, the shop page and the share screen.
Future<void> beginOrder(BuildContext context, WidgetRef ref, {required DraftVendor vendor, required String serviceType, VoidCallback? onReady}) async {
  // A second tap while the first is still asking (or reading the catalog) would open everything twice.
  if (_beginning) return;
  _beginning = true;
  try {
    await _beginOrder(context, ref, vendor: vendor, serviceType: serviceType, onReady: onReady);
  } finally {
    _beginning = false;
  }
}

bool _beginning = false;

Future<void> _beginOrder(BuildContext context, WidgetRef ref, {required DraftVendor vendor, required String serviceType, VoidCallback? onReady}) async {
  final draft = ref.read(checkoutProvider);
  final sameDraft = draft.vendor?.id == vendor.id && draft.serviceType == serviceType;
  final sameVendor = draft.vendor?.id == vendor.id;
  // Another service at the same shop keeps the files it prints too, so nothing has to be uploaded again.
  final kept = sameDraft || !sameVendor || draft.files.isEmpty ? const <DraftFile>[] : await _keptFiles(ref, vendor.id, serviceType, draft.files);
  if (!context.mounted) return;
  if (kept == null) {
    await notify(context, "Couldn't check your files", "This shop's services couldn't be loaded. Check your connection and try again. Your order is still here.");
    return;
  }
  final lost = draft.files.length - kept.length;
  if (!sameDraft && draft.hasContent && !(sameVendor && lost == 0)) {
    final service = serviceLabel(serviceType).toLowerCase();
    final ok = await confirmAction(
      context,
      title: sameVendor ? 'Start a new $service order?' : 'Leave your order at ${draft.vendor?.name ?? 'the other shop'}?',
      message: !sameVendor
          ? 'You can order from one shop at a time. Your files there will be removed.'
          : kept.isEmpty
              ? 'Your ${serviceLabel(draft.serviceType).toLowerCase()} files will be removed.'
              : "$lost of your ${draft.files.length} files can't be used for this and will be removed. The rest stay.",
      confirmLabel: 'Start new',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
  }
  final checkout = ref.read(checkoutProvider.notifier);
  if (sameVendor && !sameDraft) {
    checkout.switchService(serviceType, kept);
  } else {
    // Same shop and service: the draft carries on. Another shop: its uploads stop and a new one starts.
    checkout.begin(vendor, serviceType);
  }
  if (onReady != null) {
    onReady();
  } else {
    context.push(firstCheckoutStep(serviceType));
  }
}

/// The files [serviceType] prints too; null when the shop's catalog can't be read now.
Future<List<DraftFile>?> _keptFiles(WidgetRef ref, String vendorId, String serviceType, List<DraftFile> files) async {
  final catalog = checkoutCatalogProvider(vendorId);
  // Listened to until it's there: nothing else may be showing this shop.
  final subscription = ref.listenManual(catalog, (_, _) {});
  try {
    final loaded = await ref.read(catalog.future);
    final service = findService(loaded, serviceType);
    return service == null ? const [] : keptFor(loaded, service, files);
  } catch (_) {
    return null;
  } finally {
    subscription.close();
  }
}
