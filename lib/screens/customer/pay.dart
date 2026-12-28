import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../data/api.dart';
import '../../data/models.dart' show PaymentIntent;
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/payments.dart';
import '../../features/checkout/quote.dart';
import '../../ui/ui.dart';
import 'checkout/common.dart';
import 'checkout/razorpay_checkout.dart';

/// Payment (expoPrintbotApp app/(private)/(checkout)/pay.tsx). Money is only called "received" or "not received" when
/// the server said so; until then the payment stays pending and nothing can be paid again. Opened by Review's Pay button
/// (which arms the reviewed price) or with `?resume=1` to check a payment started earlier.

const _pollInterval = Duration(milliseconds: 2500);
const _pollTimeout = Duration(seconds: 60);

/// While Checkout is open: notices a payment finished in a UPI app or on a bank page that never reports back.
const _checkoutPoll = Duration(seconds: 5);

/// Paying for the same thing again reopens the same Razorpay order while its coupon is still held (30 min on the server).
const _reusePayment = Duration(minutes: 25);

const _refundTiming = 'Refunds usually arrive in 24–48 hours (up to 5–7 working days for some banks).';

sealed class _Phase {
  const _Phase();
}

class _Creating extends _Phase {
  const _Creating();
}

class _Checkout extends _Phase {
  const _Checkout(this.payment);
  final PaymentIntent payment;
}

/// [received]: the server has the money; false: Razorpay said so, the server hasn't yet.
class _Confirming extends _Phase {
  const _Confirming(this.received);
  final bool received;
}

/// Checkout was closed, or the app was: asking the server what happened.
class _Verifying extends _Phase {
  const _Verifying();
}

/// The server has no money for it. [failure]: why the try failed, when there was one.
class _Unpaid extends _Phase {
  const _Unpaid(this.failure);
  final String? failure;
}

/// The server couldn't be asked.
class _Unknown extends _Phase {
  const _Unknown();
}

/// No payment could be started. [changed]: the coupon stopped applying, the price changed or the shop closed since Review.
class _Failed extends _Phase {
  const _Failed(this.message, [this.changed]);
  final String message;
  final String? changed;
}

class _Timeout extends _Phase {
  const _Timeout(this.received);
  final bool received;
}

/// Paid, but the order couldn't be placed: the money is being refunded (rupees).
class _Refunded extends _Phase {
  const _Refunded(this.amount);
  final double? amount;
}

class _Success extends _Phase {
  const _Success(this.orderId);
  final String orderId;
}

class PayScreen extends ConsumerStatefulWidget {
  const PayScreen({super.key});

  @override
  ConsumerState<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends ConsumerState<PayScreen> {
  _Phase _phase = const _Creating();
  /// A new key for every Checkout, so one still sliding away never shares it with the next.
  var _checkoutKey = GlobalKey<RazorpayCheckoutState>();

  /// Changes with every new step, so a loop still waiting for an answer stops.
  int _run = 0;
  bool _started = false;

  /// "Check payment" may be about a shop other than the order in progress.
  PendingPayment? _resumed;

  /// What the Review screen showed; every attempt pays for exactly that.
  ReviewedPrice? _reviewed;

  /// The last payment asked about, for "Get help".
  String? _paymentId;

  /// The key of a payment whose creation got no answer: asking again with it can't create a second one.
  ({String signature, String key})? _unanswered;
  Timer? _checkoutTimer;

  CheckoutController get _checkout => ref.read(checkoutProvider.notifier);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final resume = queryParam(context, 'resume') == '1';
    final pending = ref.read(checkoutProvider).pendingPayment;
    if (resume) _resumed = pending;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (resume && pending != null) {
        _settle(wait: const Duration(seconds: 12));
      } else if ((_reviewed = consumePayIntent()) != null) {
        _startAttempt();
      } else {
        // Opened by a link rather than Review's Pay button: review first.
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/checkout/review');
        }
      }
    });
  }

  @override
  void dispose() {
    // Any polling loop stops; PendingPaymentWatcher takes over.
    _run++;
    _checkoutTimer?.cancel();
    super.dispose();
  }

  void _setPhase(_Phase next) {
    if (!mounted) return;
    if (next is _Checkout) _checkoutKey = GlobalKey<RazorpayCheckoutState>();
    setState(() => _phase = next);
    _checkoutTimer?.cancel();
    if (next is _Checkout) _watchCheckout();
  }

  /// Keeps every answer, and shows one that ends the wait (an order or a refund). False when there is more to wait for.
  bool _finish(PendingPayment payment, PaymentCheck check) {
    _checkout.applyPaymentCheck(payment, check);
    switch (check) {
      case PaymentOrdered(:final orderId):
        _run++;
        _setPhase(_Success(orderId));
        // The confirmation screen with the order's timeline (§5 "After payment").
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) context.pushReplacement('/checkout/success/$orderId');
        });
        return true;
      case PaymentRefunded(:final amount):
        _run++;
        Haptics.warning();
        _setPhase(_Refunded(amount ?? payment.amount));
        return true;
      default:
        return false;
    }
  }

  /// Asks the server about the pending payment until its order or refund is known, or [wait] is over. A failed try is
  /// not the last word (the customer may have paid another way since): only the deadline ends it. [paid]: Razorpay
  /// already said it was paid, so "no money yet" only means the server hasn't heard.
  Future<void> _settle({required Duration wait, bool paid = false, String? failure}) async {
    final payment = ref.read(checkoutProvider).pendingPayment;
    if (payment == null) return;
    _paymentId = payment.paymentId;
    final token = ++_run;
    final expectsPaid = paid || payment.state == PendingPaymentState.paid;
    var deadline = DateTime.now().add(wait);
    var received = false;
    PaymentCheck last = const PaymentUnknown();
    _setPhase(expectsPaid ? const _Confirming(false) : const _Verifying());

    while (true) {
      final check = await _checkout.checkPayment(payment.razorpayOrderId);
      if (!mounted || _run != token) return;
      if (_finish(payment, check)) return;
      if (check is PaymentPaid && !received) {
        received = true;
        deadline = DateTime.now().add(_pollTimeout);
        _setPhase(const _Confirming(true));
      }
      // Keep an answer over a later hiccup.
      if (check is! PaymentUnknown) last = check;
      if (DateTime.now().add(_pollInterval).isAfter(deadline)) break;
      await Future<void>.delayed(_pollInterval);
      if (!mounted || _run != token) return;
    }

    if (received || expectsPaid) {
      _setPhase(_Timeout(received));
    } else if (last is PaymentUnpaid) {
      _setPhase(_Unpaid(failure ?? last.reason));
    } else {
      _setPhase(const _Unknown());
    }
  }

  /// Opens Checkout for what Review showed: the same Razorpay order again when it's for the same thing, else a new one.
  Future<void> _startAttempt() async {
    final state = ref.read(checkoutProvider);
    final payload = state.payload();
    final price = _reviewed;
    if (state.vendor == null || payload == null || price == null) {
      _setPhase(const _Failed('Your order changed or a file is no longer available. Go back to review it.'));
      return;
    }
    final token = ++_run;
    _setPhase(const _Creating());

    // An earlier checkout may have been paid since (a UPI payment can arrive late): never open another before asking.
    final pending = state.pendingPayment;
    if (pending != null) {
      _paymentId = pending.paymentId;
      final check = await _checkout.checkPayment(pending.razorpayOrderId);
      if (!mounted || _run != token) return;
      if (_finish(pending, check)) return;
      if (check is PaymentPaid || pending.state == PendingPaymentState.paid) {
        unawaited(_settle(wait: _pollTimeout));
        return;
      }
      if (check is PaymentUnknown) {
        _setPhase(const _Unknown());
        return;
      }
    }

    // The coupon and total Review showed: if either changed since, the server refuses (COUPON_* or PRICE_CHANGED)
    // rather than charging a price the customer didn't see.
    final order = {...payload, 'vendor_id': state.vendor!.id, 'coupon_code': ?price.couponCode, 'expected_total': price.total, if (price.acceptClosed) 'accept_closed': true};
    final signature = jsonEncode(order);
    final latest = ref.read(checkoutProvider).pendingPayment;
    final reusable = latest != null && latest.signature == signature && DateTime.now().millisecondsSinceEpoch - latest.startedAt < _reusePayment.inMilliseconds ? latest : null;
    final key = reusable?.idempotencyKey ?? (_unanswered?.signature == signature ? _unanswered!.key : const Uuid().v4());
    _unanswered = (signature: signature, key: key);
    try {
      final payment = await ref.read(apiProvider).createPayment(order, key);
      _unanswered = null;
      _paymentId = payment.paymentId;
      _checkout.setPendingPayment(PendingPayment(
        paymentId: payment.paymentId,
        razorpayOrderId: payment.razorpayOrderId,
        amount: payment.amount,
        vendorId: state.vendor!.id,
        vendorName: state.vendor!.name,
        startedAt: reusable?.startedAt ?? DateTime.now().millisecondsSinceEpoch,
        state: PendingPaymentState.checking,
        draftId: state.draftId,
        signature: signature,
        idempotencyKey: key,
      ));
      if (!mounted || _run != token) return;
      if (payment.status == 'paid' || payment.orderId != null) {
        unawaited(_settle(wait: _pollTimeout, paid: true));
        return;
      }
      _setPhase(_Checkout(payment));
    } on ApiError catch (error) {
      if (!mounted || _run != token) return;
      // COUPON_* or PRICE_CHANGED: Review shows the new price once the quote is asked for again.
      final reason = error.reason;
      final changed = (reason?.startsWith('COUPON_') ?? false) ? 'coupon' : (reason == 'PRICE_CHANGED' ? 'price' : (reason == 'SHOP_CLOSED' ? 'closed' : null));
      if (changed == 'closed') {
        ref.invalidate(checkoutVendorProvider(state.vendor!.id));
      } else if (changed != null) {
        QuoteCache.clear();
        unawaited(ref.read(draftQuoteProvider.notifier).refetch());
      }
      Haptics.error();
      _setPhase(_Failed(error.message, changed));
    }
  }

  /// While Checkout is open the server may hear about the payment first: close Checkout then.
  void _watchCheckout() {
    final token = _run;
    _checkoutTimer = Timer.periodic(_checkoutPoll, (_) async {
      final payment = ref.read(checkoutProvider).pendingPayment;
      if (payment == null) return;
      final check = await _checkout.checkPayment(payment.razorpayOrderId);
      if (!mounted || _run != token || check is PaymentUnpaid || check is PaymentUnknown) return;
      if (!_finish(payment, check)) unawaited(_settle(wait: _pollTimeout, paid: true));
    });
  }

  void _onSuccess(RazorpaySuccess result) {
    final payment = ref.read(checkoutProvider).pendingPayment;
    if (payment == null) return;
    final token = ++_run;
    _checkout.setPendingPayment(payment.withState(PendingPaymentState.paid));
    _setPhase(const _Confirming(false));
    () async {
      try {
        // The server checks the signature and asks Razorpay; the app's success isn't trusted.
        final confirmation = await ref.read(apiProvider).confirmPayment(razorpayOrderId: result.orderId, paymentId: result.paymentId, signature: result.signature);
        if (!mounted || _run != token) return;
        final orderId = asString(confirmation['order_id']);
        if (orderId != null) {
          _finish(payment, PaymentOrdered(orderId));
          return;
        }
        if (confirmation['status'] == 'refunded') {
          _finish(payment, const PaymentRefunded(null));
          return;
        }
      } catch (_) {
        // Falls through to polling: the webhook or the reconciler still places the order.
      }
      if (mounted && _run == token) await _settle(wait: _pollTimeout, paid: true);
    }();
  }

  /// The customer may have paid in a UPI app and closed Checkout before it noticed; UPI confirmations can take a few
  /// seconds to reach the server, so ask for a short while.
  void _onDismiss(RazorpayFailure? failure) => _settle(
        wait: failure != null ? const Duration(seconds: 4) : const Duration(seconds: 12),
        failure: failure != null ? failure.description ?? "The payment didn't go through." : null,
      );

  void _onLoadError(bool opened) {
    if (opened) {
      _settle(wait: const Duration(seconds: 12));
      return;
    }
    // Checkout never opened, so nothing can have been paid in it.
    _run++;
    final payment = ref.read(checkoutProvider).pendingPayment;
    if (payment != null) _checkout.setPendingPayment(payment.withState(PendingPaymentState.unpaid));
    _setPhase(const _Failed("Couldn't load Razorpay checkout. Check your connection and try again."));
  }

  void _contactSupport() => context.push(_paymentId != null ? '/support/create?paymentId=${Uri.encodeComponent(_paymentId!)}' : '/support/create');
  void _checkAgain() => _settle(wait: const Duration(seconds: 4));
  void _back() => context.canPop() ? context.pop() : context.go('/checkout/review');

  @override
  Widget build(BuildContext context) {
    final vendor = ref.watch(checkoutProvider.select((s) => s.vendor));
    final phase = _phase;
    final shop = _resumed?.vendorName ?? vendor?.name;
    final shopName = shop ?? 'the shop';
    final amount = phase is _Checkout ? formatMoney(phase.payment.amount) : null;
    final help = PbButton(label: 'Get help', icon: LucideIcons.life_buoy, variant: ButtonVariant.plain, onPressed: _contactSupport);
    // Android's Back must not leave while the payment's state is being worked out; with Checkout open it closes Checkout.
    final holdBack = phase is _Creating || phase is _Confirming || phase is _Verifying || phase is _Success || phase is _Checkout;

    final Widget card = switch (phase) {
      _Creating() || _Checkout() || _Verifying() || _Confirming() || _Success() => _ProcessingCard(key: const ValueKey('processing'), phase: phase, amount: amount, shopName: shopName),
      _Timeout(:final received) => _ResultCard(
          key: ValueKey('timeout-$received'),
          tone: TileTone.warning,
          title: received ? 'Still placing your order' : 'Still confirming your payment',
          body: received
              ? "Your payment was received, but the shop's confirmation is taking longer than usual."
              : "Razorpay says you paid, but PrintBot hasn't got the payment yet. This can take a few minutes.",
          note: "Please don't pay again. Your order shows up in Orders as soon as it's confirmed — if it can't be placed, you get a full refund.",
          children: [
            PbButton(label: 'Check again', size: ButtonSize.lg, fullWidth: true, onPressed: _checkAgain),
            PbButton(label: 'Go to my orders', variant: ButtonVariant.secondary, fullWidth: true, onPressed: () => context.go('/orders')),
            help,
          ],
        ),
      _Unknown() => _ResultCard(
          key: const ValueKey('unknown'),
          tone: TileTone.warning,
          icon: LucideIcons.wifi_off,
          title: "We couldn't check your payment",
          body: 'It may have gone through. Check your internet connection, then check again.',
          note: "Please don't pay again until we know. If you paid, your order is placed on its own.",
          children: [
            PbButton(label: 'Check again', size: ButtonSize.lg, fullWidth: true, onPressed: _checkAgain),
            PbButton(label: 'Go to my orders', variant: ButtonVariant.secondary, fullWidth: true, onPressed: () => context.go('/orders')),
            help,
          ],
        ),
      _Refunded(:final amount) => _ResultCard(
          key: const ValueKey('refunded'),
          tone: TileTone.warning,
          icon: LucideIcons.rotate_ccw,
          title: 'Your payment is being refunded',
          body: "$shopName couldn't take this order, so we didn't place it. ${amount != null ? formatMoney(amount) : 'Your payment'} is on its way back to the account you paid from.",
          note: _refundTiming,
          children: [
            PbButton(label: 'Choose another shop', size: ButtonSize.lg, fullWidth: true, onPressed: () => context.go('/home')),
            PbButton(label: 'View payments', variant: ButtonVariant.secondary, fullWidth: true, onPressed: () => context.go('/payments')),
            help,
          ],
        ),
      _Unpaid(:final failure) => _ResultCard(
          key: ValueKey('unpaid-$failure'),
          tone: failure != null ? TileTone.danger : TileTone.neutral,
          title: failure != null ? "Payment didn't go through" : 'No payment yet',
          body: failure ?? "We haven't received a payment for this order.",
          note: 'If your UPI app or bank says you paid, wait a minute and check again. If money left your account for a failed try, it comes back automatically.',
          shake: failure != null,
          children: [
            PbButton(label: 'Try again', size: ButtonSize.lg, fullWidth: true, onPressed: () => _reviewed != null ? _startAttempt() : dismissTo(context, '/checkout/review')),
            PbButton(label: 'Check again', variant: ButtonVariant.secondary, fullWidth: true, onPressed: _checkAgain),
            help,
          ],
        ),
      _Failed(:final message, :final changed) when changed != null => _ResultCard(
          key: ValueKey('changed-$changed'),
          tone: TileTone.warning,
          icon: changed == 'coupon' ? LucideIcons.ticket_x : (changed == 'closed' ? LucideIcons.clock : LucideIcons.circle_exclamation_point),
          title: changed == 'coupon' ? "This offer can't be used" : (changed == 'closed' ? 'The shop has closed' : 'The price has changed'),
          body: changed == 'price' ? 'Your order now costs a different amount from the total you reviewed.' : message,
          note: changed == 'coupon'
              ? 'No payment was started. Go back to see your order\'s price without it, or choose another offer.'
              : (changed == 'closed' ? 'No payment was started. Go back if you still want to order for when it opens.' : 'No payment was started. Go back to see the new total, then pay.'),
          children: [
            PbButton(label: 'Back to review', size: ButtonSize.lg, fullWidth: true, onPressed: _back),
            help,
          ],
        ),
      _Failed(:final message) => _ResultCard(
          key: ValueKey('failed-$message'),
          tone: TileTone.danger,
          title: "Couldn't start the payment",
          body: message,
          note: 'No payment was started, so you can safely try again.',
          shake: true,
          children: [
            PbButton(label: 'Try again', size: ButtonSize.lg, fullWidth: true, onPressed: _startAttempt),
            PbButton(label: 'Back to review', variant: ButtonVariant.secondary, fullWidth: true, onPressed: _back),
            help,
          ],
        ),
    };

    final screen = PbScreen(
      titleWidget: NavTitle(title: 'Payment', subtitle: shop),
      showBack: false,
      padded: true,
      topPadding: 24,
      gap: 16,
      children: [
        SmoothSwitcher(child: card),
        const _SecureNote(),
      ],
    );

    return PopScope(
      canPop: !holdBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (phase is _Checkout) _checkoutKey.currentState?.handleBack();
      },
      child: Stack(children: [
        screen,
        // Checkout rises over the screen like the Expo app's full-screen modal.
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 300)),
            reverseDuration: Motion.of(context, const Duration(milliseconds: 220)),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(animation), child: child),
            child: phase is _Checkout
                ? RazorpayCheckout(
                    key: _checkoutKey,
                    options: RazorpayOptions(
                      keyId: phase.payment.keyId,
                      orderId: phase.payment.razorpayOrderId,
                      amountPaise: phase.payment.amountPaise,
                      currency: phase.payment.currency,
                      description: phase.payment.description ?? '${vendor?.name ?? 'PrintBot'} order',
                      prefill: phase.payment.prefill,
                    ),
                    onSuccess: _onSuccess,
                    onDismiss: _onDismiss,
                    onLoadError: _onLoadError,
                  )
                : const SizedBox.shrink(key: ValueKey('closed')),
          ),
        ),
      ]),
    );
  }
}

enum _StepState { done, current, upcoming }

/// Where the payment is, as three plain steps.
List<_StepState> _stepsFor(_Phase phase) => switch (phase) {
      _Creating() => const [_StepState.current, _StepState.upcoming, _StepState.upcoming],
      _Checkout() || _Verifying() => const [_StepState.done, _StepState.current, _StepState.upcoming],
      _Confirming(:final received) => received ? const [_StepState.done, _StepState.done, _StepState.current] : const [_StepState.done, _StepState.current, _StepState.upcoming],
      _ => const [_StepState.done, _StepState.done, _StepState.done],
    };

/// The processing state: a slowly turning brand ring around a shield, what's happening in one line, the amount and
/// shop, and three steps (prepare → pay → confirm with the shop) so the wait never feels stuck.
class _ProcessingCard extends StatelessWidget {
  const _ProcessingCard({super.key, required this.phase, required this.amount, required this.shopName});
  final _Phase phase;
  final String? amount;
  final String shopName;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final steps = _stepsFor(phase);
    final (title, body) = switch (phase) {
      _Creating() || _Checkout() => ('Opening secure checkout', amount != null ? '$amount to $shopName' : 'Preparing your payment'),
      _Verifying() => ('Checking your payment', 'One moment while we check if it came through.'),
      _Confirming(:final received) => received
          ? ('Payment received', 'Confirming the order with the shop. This usually takes a few seconds; keep the app open.')
          : ('Confirming your payment', "Razorpay says you paid. We're checking it now; keep the app open."),
      _ => ('Order sent to $shopName', 'Opening your order…'),
    };
    final done = phase is _Success;
    return PbCard(
      inset: false,
      padded: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            liveRegion: true,
            child: Column(children: [
              _Spinner(done: done),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: AnimatedSwitcher(
                  duration: Motion.of(context, const Duration(milliseconds: 200)),
                  child: Column(key: ValueKey(title + body), children: [
                    Semantics(header: true, child: PbText(title, variant: TextVariant.title2, align: TextAlign.center)),
                    const SizedBox(height: 6),
                    PbText(body, variant: TextVariant.callout, tone: TextTone.textSecondary, align: TextAlign.center),
                  ]),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Step(state: steps[0], label: 'Prepare your payment'),
              const SizedBox(height: 12),
              _Step(state: steps[1], label: phase is _Verifying ? 'Checking with Razorpay' : 'Pay with Razorpay'),
              const SizedBox(height: 12),
              _Step(state: steps[2], label: 'Confirm with the shop'),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.state, required this.label});
  final _StepState state;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final duration = Motion.of(context, const Duration(milliseconds: 200));
    return Semantics(
      container: true,
      label: '$label, ${switch (state) { _StepState.done => 'done', _StepState.current => 'in progress', _StepState.upcoming => 'next' }}',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 24),
        child: Row(children: [
          AnimatedContainer(
            duration: duration,
            curve: Motion.ease,
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: switch (state) { _StepState.done => p.success, _StepState.current => p.accentSubtle, _StepState.upcoming => Colors.transparent },
              shape: BoxShape.circle,
              border: state == _StepState.upcoming ? Border.all(color: p.borderStrong, width: 1.5) : null,
            ),
            child: AnimatedSwitcher(
              duration: duration,
              transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: FadeTransition(opacity: animation, child: child)),
              child: switch (state) {
                _StepState.done => Icon(LucideIcons.check, key: const ValueKey('done'), size: 12, color: p.onAccent),
                _StepState.current => Padding(
                    key: const ValueKey('current'),
                    padding: const EdgeInsets.all(5),
                    child: CircularProgressIndicator(strokeWidth: 2, color: p.accentText),
                  ),
                _StepState.upcoming => const SizedBox.shrink(key: ValueKey('upcoming')),
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: PbText(label, variant: state == _StepState.current ? TextVariant.subheadStrong : TextVariant.subhead, tone: state == _StepState.upcoming ? TextTone.textTertiary : TextTone.text)),
        ]),
      ),
    );
  }
}

/// A brand arc turning around a shield (still with Reduce Motion); a green tick once done.
class _Spinner extends StatefulWidget {
  const _Spinner({required this.done});
  final bool done;

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(_Spinner old) {
    super.didUpdateWidget(old);
    _update();
  }

  void _update() {
    if (widget.done || Motion.reduced(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    const size = 88.0;
    final duration = Motion.of(context, const Duration(milliseconds: 250));
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(alignment: Alignment.center, children: [
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: widget.done ? p.successSubtle : p.accentSubtle),
            duration: duration,
            builder: (context, color, _) => CustomPaint(size: const Size.square(size), painter: _RingPainter(color: color ?? p.accentSubtle)),
          ),
          AnimatedOpacity(
            opacity: widget.done ? 0 : 1,
            duration: duration,
            child: RotationTransition(turns: _spin, child: CustomPaint(size: const Size.square(size), painter: _ArcPainter(color: p.accent))),
          ),
          AnimatedContainer(
            duration: duration,
            width: size - 28,
            height: size - 28,
            decoration: BoxDecoration(color: widget.done ? p.successSubtle : p.accentSubtle, borderRadius: BorderRadius.circular(30)),
            child: AnimatedSwitcher(
              duration: duration,
              transitionBuilder: (child, animation) => ScaleTransition(scale: Tween<double>(begin: 0.6, end: 1).animate(animation), child: FadeTransition(opacity: animation, child: child)),
              child: widget.done
                  ? Icon(LucideIcons.circle_check, key: const ValueKey('done'), size: 30, color: p.successText)
                  : Icon(LucideIcons.shield_check, key: const ValueKey('shield'), size: 30, color: p.accentText),
            ),
          ),
        ]),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(
        size.center(Offset.zero),
        (size.width - 4) / 2,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color;
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: (size.width - 4) / 2);
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * 0.28,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color;
}

/// A finished state: toned icon tile, title, what happened, a reassurance line, then its actions. Fades in; a failure
/// also shakes once.
class _ResultCard extends StatelessWidget {
  const _ResultCard({super.key, required this.tone, required this.title, required this.body, required this.note, required this.children, this.icon, this.shake = false});
  final TileTone tone;
  final IconData? icon;
  final String title, body, note;
  final List<Widget> children;
  final bool shake;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final glyph = icon ?? (tone == TileTone.danger ? LucideIcons.circle_exclamation_point : (tone == TileTone.warning ? LucideIcons.clock : LucideIcons.circle_x));
    final actions = [...children];
    final help = actions.isNotEmpty && actions.last is PbButton && (actions.last as PbButton).variant == ButtonVariant.plain ? actions.removeLast() : null;
    return _ShakeOnce(
      enabled: shake,
      child: PbCard(
        inset: false,
        padded: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Column(children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: Motion.reduced(context) ? 1 : 0.7, end: 1),
                    duration: Motion.of(context, const Duration(milliseconds: 260)),
                    curve: Motion.ease,
                    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                    child: IconTile(glyph, tone: tone, size: 64, iconSize: 30, round: true),
                  ),
                  const SizedBox(height: 10),
                  Semantics(header: true, child: PbText(title, variant: TextVariant.title2, align: TextAlign.center)),
                  const SizedBox(height: 10),
                  PbText(body, variant: TextVariant.callout, tone: TextTone.textSecondary, align: TextAlign.center),
                ]),
              ),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: Icon(LucideIcons.info, size: 16, color: p.textSecondary)),
                const SizedBox(width: 8),
                Expanded(child: PbText(note, variant: TextVariant.footnote, tone: TextTone.textSecondary)),
              ]),
            ),
            const SizedBox(height: 18),
            ...spaced(actions, 10),
            if (help != null) ...[const SizedBox(height: 12), Center(child: help)],
          ]),
        ),
      ),
    );
  }
}

/// Shakes its child once when it first appears (a payment that failed), with the error haptic.
class _ShakeOnce extends StatefulWidget {
  const _ShakeOnce({required this.enabled, required this.child});
  final bool enabled;
  final Widget child;

  @override
  State<_ShakeOnce> createState() => _ShakeOnceState();
}

class _ShakeOnceState extends State<_ShakeOnce> {
  int? _trigger;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _trigger = 1);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Shake(trigger: _trigger, child: widget.child);
}

/// Razorpay reassurance line with a shield icon.
class _SecureNote extends StatelessWidget {
  const _SecureNote();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.shield_check, size: 14, color: p.textTertiary)),
        const SizedBox(width: 6),
        const Flexible(child: PbText('Payments are processed by Razorpay. PrintBot never sees your card or UPI PIN.', variant: TextVariant.footnote, tone: TextTone.textTertiary)),
      ]),
    );
  }
}
