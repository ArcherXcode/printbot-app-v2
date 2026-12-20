import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format.dart';
import '../../../core/router.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/payments.dart';
import '../../../ui/ui.dart';

/// How often to ask again while a payment may have gone through.
const _recheck = Duration(seconds: 10);

/// Follows a payment the Pay screen left unfinished (expoPrintbotApp components/checkout/PendingPaymentWatcher.tsx): the
/// phone closed the app during a UPI payment, the customer walked away, or the connection dropped. Asks when it starts and
/// whenever the app comes back to the front, and keeps asking while it may be paid. An order that turns up clears its
/// draft and opens the confirmation screen. The Pay screen does its own checking while it's in front.
///
/// Wrap the signed-in customer area with it (the Expo app mounts it in app/(private)/_layout.tsx).
class PendingPaymentWatcher extends ConsumerStatefulWidget {
  const PendingPaymentWatcher({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<PendingPaymentWatcher> createState() => _PendingPaymentWatcherState();
}

class _PendingPaymentWatcherState extends ConsumerState<PendingPaymentWatcher> with WidgetsBindingObserver {
  late final GoRouter _router = ref.read(routerProvider);
  Timer? _timer;
  String? _watching;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router.routerDelegate.addListener(_restart);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restart());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.routerDelegate.removeListener(_restart);
    _timer?.cancel();
    super.dispose();
  }

  String get _path => _router.routerDelegate.currentConfiguration.uri.path;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _ask(++_run);
  }

  /// Starts (or stops) watching when the pending payment or the screen changes.
  void _restart() {
    if (!mounted) return;
    final id = ref.read(checkoutProvider).pendingPayment?.razorpayOrderId;
    final paying = _path.startsWith('/checkout/pay');
    final next = id != null && !paying ? id : null;
    if (next == _watching) return;
    _watching = next;
    _timer?.cancel();
    final run = ++_run;
    if (next != null) _ask(run);
  }

  Future<void> _ask(int run) async {
    _timer?.cancel();
    if (_watching == null) return;
    final controller = ref.read(checkoutProvider.notifier);
    final payment = ref.read(checkoutProvider).pendingPayment;
    if (payment == null) return;
    final check = await controller.checkPayment(payment.razorpayOrderId);
    if (!mounted || run != _run) return;
    controller.applyPaymentCheck(payment, check);

    switch (check) {
      case PaymentOrdered(:final orderId):
        final path = _path;
        // Don't pull someone out of a form they're filling in: tell them instead.
        final inTabs = path.startsWith('/home') || path.startsWith('/orders') || path.startsWith('/account');
        if (inTabs || path.startsWith('/checkout')) {
          unawaited(_router.push('/checkout/success/$orderId'));
        } else {
          Toasts.success('Your order is placed', description: '${orderRef(orderId)} at ${payment.vendorName.isNotEmpty ? payment.vendorName : 'the shop'}. Find it in Orders.');
        }
      case PaymentRefunded(:final amount):
        Toasts.info(
          'Your payment is being refunded',
          description: "${payment.vendorName.isNotEmpty ? payment.vendorName : 'The shop'} couldn't take the order. ${formatMoney(amount ?? payment.amount)} is on its way back.",
        );
      default:
        if (isPaymentUnresolved(ref.read(checkoutProvider).pendingPayment)) {
          _timer = Timer(_recheck, () => _ask(run));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(checkoutProvider.select((s) => s.pendingPayment?.razorpayOrderId), (_, _) => _restart());
    return widget.child;
  }
}
