import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../ui/ui.dart';

/// After a sign-up: signs straight in with the same details, as the Expo app does. Signed in, it welcomes the person
/// (toast; SignInGreeting plays) and the router takes them home; if the account has a two-step code, or signing in fails,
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
  try {
    final result = await session.signIn(username, password);
    if (result is TwoFactorRequired) {
      router.go('/login');
      return;
    }
    Toasts.success(welcomeTitle, description: welcomeDescription);
    // Signed in: the router sends the account to its home.
  } on ApiError {
    Toasts.success(fallbackTitle, description: 'Please sign in.');
    router.go('/login');
  }
}
