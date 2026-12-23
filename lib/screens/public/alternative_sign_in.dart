import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/google_sign_in.dart';
import '../../features/auth/google_widgets.dart';
import '../../features/auth/methods_api.dart';
import '../../features/auth/platform_credentials.dart';
import '../../ui/ui.dart';
import 'auth_success.dart';

/// The ways in besides the password (reactPrintbotDashboard AlternativeSignIn.tsx): "Sign in with a passkey" (no
/// username, password or second step) and "Continue with Google". Each shows only when `GET /auth/methods/config` says
/// the server offers it; with neither, nothing at all. Signed in, the router takes the account home; an account with
/// two-step verification goes on to its code; a Google account PrintBot doesn't know goes to [onGoogleSignup]. A refusal
/// shows under the buttons; a closed sheet shows nothing.
class AlternativeSignIn extends ConsumerStatefulWidget {
  const AlternativeSignIn({
    super.key,
    this.passkey = true,
    this.google = true,
    this.googleLabel = 'Continue with Google',
    this.divider = 'or',
    required this.onGoogleSignup,
    this.welcome,
  });

  final bool passkey, google;
  final String googleLabel;

  /// The words on the rule above the buttons; none when null.
  final String? divider;
  final void Function(GoogleSignupRequired pending) onGoogleSignup;

  /// A toast after signing in (sign-up screens: an existing Google account signs in instead of signing up).
  final String? welcome;

  @override
  ConsumerState<AlternativeSignIn> createState() => _AlternativeSignInState();
}

enum _Way { passkey, google }

class _AlternativeSignInState extends ConsumerState<AlternativeSignIn> {
  _Way? _busy;
  String? _error;
  int _shake = 0;

  Future<void> _run(_Way way, Future<SignInResult?> Function() attempt) async {
    if (_busy != null) return;
    setState(() {
      _busy = way;
      _error = null;
    });
    final router = GoRouter.of(context);
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final reduced = Motion.reduced(context);
    try {
      final result = await attempt();
      switch (result) {
        case null:
          break; // The sheet was closed.
        case GoogleSignupRequired():
          widget.onGoogleSignup(result);
        case TwoFactorRequired():
          router.push('/two-factor', extra: result);
        case SignedIn():
          Haptics.success();
          if (widget.welcome != null) {
            Toasts.success(widget.welcome!);
            showSuccessFrame(overlay, reduced: reduced);
          }
        // Signed in: the router sends the account to its home.
      }
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      _fail(error.message);
    } on ApiError catch (error) {
      _fail(error.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    Haptics.error();
    setState(() {
      _error = message;
      _shake++;
    });
  }

  Future<SignInResult?> _withPasskey() async {
    final options = await ref.read(methodsApiProvider).passkeyLoginOptions();
    final credential = await ref.read(platformCredentialsProvider).getPasskey(options.publicKey);
    return ref.read(sessionProvider.notifier).signInWithPasskey(options.ceremonyId, credential);
  }

  Future<SignInResult?> _withGoogle(SignInMethodsConfig config) async {
    final token = await requestGoogleIdToken(context, ref, config);
    if (token == null) return null;
    return ref.read(sessionProvider.notifier).signInWithGoogle(token);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(signInMethodsConfigProvider).value ?? SignInMethodsConfig.off;
    final showPasskey = widget.passkey && _passkeysShown(ref, config);
    final showGoogle = widget.google && googleOffered(ref, config);
    if (!showPasskey && !showGoogle) return const SizedBox.shrink();
    return FadeSlideIn(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (widget.divider != null) OrRule(label: widget.divider!),
        if (showPasskey)
          PbButton(
            label: 'Sign in with a passkey',
            icon: LucideIcons.key_round,
            variant: ButtonVariant.secondary,
            size: ButtonSize.lg,
            fullWidth: true,
            loading: _busy == _Way.passkey,
            onPressed: _busy == null ? () => _run(_Way.passkey, _withPasskey) : null,
          ),
        if (showGoogle)
          GoogleButton(
            label: widget.googleLabel,
            loading: _busy == _Way.google,
            onPressed: _busy == null ? () => _run(_Way.google, () => _withGoogle(config)) : null,
          ),
        if (_error != null) Shake(trigger: _shake, child: PbBanner(tone: BannerTone.danger, text: _error!)),
      ], 12)),
    );
  }
}

bool _passkeysShown(WidgetRef ref, SignInMethodsConfig config) => config.passkeys && ref.watch(platformCredentialsProvider).passkeysSupported;

/// Whether [AlternativeSignIn] shows anything, so a screen can leave it (and the gap before it) out.
bool alternativeSignInShown(WidgetRef ref, {bool passkey = true, bool google = true}) {
  final config = ref.watch(signInMethodsConfigProvider).value ?? SignInMethodsConfig.off;
  return (passkey && _passkeysShown(ref, config)) || (google && googleOffered(ref, config));
}

/// "or" between two ways in, on a hairline. A long label (large text) wraps, keeping a bit of line on each side.
class OrRule extends StatelessWidget {
  const OrRule({super.key, this.label = 'or'});
  final String label;

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Container(height: 1, color: context.pb.border));
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) => Row(children: [
          line,
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: math.max(0, constraints.maxWidth - 64)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: PbText(label, variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center),
            ),
          ),
          line,
        ]),
      ),
    );
  }
}
