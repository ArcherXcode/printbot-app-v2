import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../ui/ui.dart';

/// The "you're in" moment after a verified code or a new account: the screen fills with brand blue, a white disc grows
/// in with the check drawn on it, then it fades away to the account's home. It sits on the root overlay, so the router
/// can switch to the home screen underneath while it plays (the session decides where to go, not this). Skipped with
/// Reduce Motion. Take [overlay] before awaiting the sign-in: the screen may be gone by the time it succeeds.
void showSuccessFrame(OverlayState? overlay, {required bool reduced}) {
  if (overlay == null || reduced || !overlay.mounted) return;
  late final OverlayEntry entry;
  var removed = false;
  entry = OverlayEntry(
    builder: (_) => _SuccessFrame(onDone: () {
      if (removed) return;
      removed = true;
      entry.remove();
    }),
  );
  overlay.insert(entry);
}

class _SuccessFrame extends StatefulWidget {
  const _SuccessFrame({required this.onDone});
  final VoidCallback onDone;

  @override
  State<_SuccessFrame> createState() => _SuccessFrameState();
}

class _SuccessFrameState extends State<_SuccessFrame> with SingleTickerProviderStateMixin {
  static const _fadeOutStart = 0.78;
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1150));
  late final _fadeIn = CurvedAnimation(parent: _controller, curve: const Interval(0, 0.12, curve: Curves.easeOut));
  late final _fadeOut = CurvedAnimation(parent: _controller, curve: const Interval(_fadeOutStart, 1, curve: Curves.easeInCubic));

  @override
  void initState() {
    super.initState();
    _controller.forward().whenCompleteOrCancel(widget.onDone);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => IgnorePointer(
        // Taps wait while it plays, then go through to the home screen as it fades.
        ignoring: _controller.value >= _fadeOutStart,
        child: Opacity(opacity: (_fadeIn.value * (1 - _fadeOut.value)).clamp(0.0, 1.0), child: child),
      ),
      child: AnnotatedRegion(
        value: brandStatusBar(context, darkBottom: true),
        child: ColoredBox(
          color: p.brandSurface,
          child: Center(
            child: SuccessCheck(discColor: p.onBrand, checkColor: p.brandSurface, haloColor: p.onBrand.withValues(alpha: 0.3), haptic: false),
          ),
        ),
      ),
    );
  }
}

/// After a sign-up: signs straight in with the same details, as the Expo app does. Signed in, it welcomes the person
/// (toast + success frame) and the router takes them home; if the account has a two-step code, or signing in fails,
/// they land on Sign in (with [fallbackTitle] "Please sign in." when it failed).
Future<void> signInAfterSignup(
  BuildContext context,
  WidgetRef ref, {
  required String username,
  required String password,
  required String welcomeTitle,
  String? welcomeDescription,
  required String fallbackTitle,
}) async {
  final session = ref.read(sessionProvider.notifier);
  final router = GoRouter.of(context);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final reduced = Motion.reduced(context);
  try {
    final result = await session.signIn(username, password);
    if (result is TwoFactorRequired) {
      router.go('/login');
      return;
    }
    Toasts.success(welcomeTitle, description: welcomeDescription);
    showSuccessFrame(overlay, reduced: reduced);
    // Signed in: the router sends the account to its home.
  } on ApiError {
    Toasts.success(fallbackTitle, description: 'Please sign in.');
    router.go('/login');
  }
}
