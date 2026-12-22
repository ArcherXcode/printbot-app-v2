import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';
import 'auth_scaffold.dart';
import 'auth_success.dart';
import 'code_input.dart';

/// The two-step code at sign-in (expoPrintbotApp app/(public)/twoFactor.tsx): six digit boxes that send the code as the
/// last digit goes in. A wrong code shakes the boxes, clears them and says why; a right one plays the success frame
/// while the router takes the account home. Also the one-time email check of accounts from before email verification
/// (method `email_verification`), which may be followed by the authenticator code on this same screen.
class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key, required this.challenge});
  final TwoFactorRequired challenge;

  /// Opened without a challenge: Expo's defaults for missing params (no challenge id, email), so Verify says the
  /// sign-in has expired.
  static const missing = TwoFactorRequired(challengeId: '', method: 'email_totp');

  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  String _code = '';
  String? _error;
  String? _note;
  bool _busy = false;
  int _shake = 0;
  // Kept when the route is rebuilt without its challenge, so the screen doesn't change on its way out.
  late TwoFactorRequired _challenge = widget.challenge;

  @override
  void didUpdateWidget(TwoFactorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.challenge.challengeId.isNotEmpty) _challenge = widget.challenge;
  }

  Future<void> _submit([String? value]) async {
    if (_busy) return;
    final code = value ?? _code;
    final problem = twoFactorError(_challenge.challengeId, code);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    final session = ref.read(sessionProvider.notifier);
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final reduced = Motion.reduced(context);
    try {
      final result = await session.verifyTwoFactor(_challenge.challengeId, code);
      if (result is TwoFactorRequired) {
        // The email is confirmed; this account also has an authenticator, asked for next.
        Haptics.success();
        if (mounted) {
          setState(() {
            _challenge = result;
            _code = '';
            _note = 'Email confirmed. Now enter the code from your authenticator app.';
          });
        }
        return;
      }
      Haptics.success();
      showSuccessFrame(overlay, reduced: reduced);
      // Signed in: the router sends the account to its home.
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _code = '';
        _error = error.message;
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthScaffold(
        back: true,
        title: _challenge.method == 'email_verification' ? 'Confirm your email' : 'Enter your code',
        subtitle: switch (_challenge.method) {
          'authenticator' => 'Open your authenticator app and type the 6-digit code.',
          'email_verification' =>
            "We've sent a 6-digit code to ${_challenge.emailHint ?? 'your email'}. Enter it to confirm the address; you only need to do this once.",
          _ => "We've emailed you a 6-digit code. It expires in a few minutes.",
        },
        children: [
          if (_note != null && _error == null) PbBanner(tone: BannerTone.success, text: _note!),
          Shake(
            trigger: _shake,
            child: CodeInput(value: _code, onChanged: (value) => setState(() => _code = value), onComplete: _submit, error: _error != null, autofocus: true),
          ),
          if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
          PbButton(label: 'Verify', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _code.length == 6 ? _submit : null),
          PbButton(label: 'Back to sign in', variant: ButtonVariant.plain, fullWidth: true, onPressed: () => context.canPop() ? context.pop() : context.go('/login')),
        ],
      );
}
