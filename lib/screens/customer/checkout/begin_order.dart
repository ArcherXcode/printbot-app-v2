import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart';
import '../../../ui/dialogs.dart';

/// Starts (or continues) a draft for [vendor] + [serviceType], asking once before throwing away a draft from another
/// shop or service (expoPrintbotApp lib/checkout/beginOrder.ts, §1.6 "every destructive action asks once"). The checkout
/// remembers the shop for "Print at … again". Then [onReady] runs; without one, the service's first checkout step opens
/// (Files, Your document, or Options for stationery). Used by Home, the shop page and the share screen.
Future<void> beginOrder(BuildContext context, WidgetRef ref, {required DraftVendor vendor, required String serviceType, VoidCallback? onReady}) async {
  final draft = ref.read(checkoutProvider);
  final sameDraft = draft.vendor?.id == vendor.id && draft.serviceType == serviceType;
  if (!sameDraft && draft.hasContent) {
    final sameVendor = draft.vendor?.id == vendor.id;
    final ok = await confirmAction(
      context,
      title: sameVendor ? 'Start a new ${serviceLabel(serviceType).toLowerCase()} order?' : 'Leave your order at ${draft.vendor?.name ?? 'the other shop'}?',
      message: sameVendor
          ? 'Your ${serviceLabel(draft.serviceType).toLowerCase()} order in progress will be cleared.'
          : 'You can order from one shop at a time. Your files there will be removed.',
      confirmLabel: 'Start new',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
  }
  // Same shop and service: the draft carries on. Otherwise its uploads stop and a new one starts.
  ref.read(checkoutProvider.notifier).begin(vendor, serviceType);
  if (onReady != null) {
    onReady();
  } else {
    context.push(firstCheckoutStep(serviceType));
  }
}
