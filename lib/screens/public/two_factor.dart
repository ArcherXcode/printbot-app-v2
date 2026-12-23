import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart' show pluralize;
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';
import 'auth_scaffold.dart';
import 'auth_success.dart';
import 'code_input.dart';

/// The two-step code at sign-in (expoPrintbotApp app/(public)/twoFactor.tsx): six digit boxes that send the code as the
/// last digit goes in. A wrong code shakes the boxes, clears them and says why; a right one plays the success frame
/// while the router takes the account home. Also the one-time email check of accounts from before email verification
/// (method `email_verification`), which may be followed by the authenticator code on this same screen. At the
/// authenticator step, "Use a recovery code" takes one of the account's one-time codes (XXXXX-XXXXX, any case) instead.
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

  /// A recovery code instead of the authenticator's (only at the authenticator step).
  bool _recovery = false;
  final _recoveryCode = TextEditingController();

  @override
  void dispose() {
    _recoveryCode.dispose();
    super.dispose();
  }

  bool get _usingRecovery => _recovery && _challenge.method == 'authenticator';

  void _toggleRecovery() {
    Haptics.select();
    setState(() {
      _recovery = !_recovery;
      _error = null;
      _code = '';
      _recoveryCode.clear();
    });
  }

  Future<void> _submitRecovery() async {
    if (_busy) return;
    final problem = recoveryCodeError(_challenge.challengeId, _recoveryCode.text);
    if (problem != null) {
      setState(() {
        _error = problem;
        _shake++;
      });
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
      final result = await session.verifyRecoveryCode(_challenge.challengeId, _recoveryCode.text);
      Haptics.success();
      final left = result is SignedIn ? result.recoveryCodesRemaining : null;
      if (left != null && left <= 3) {
        Toasts.info(
          left == 0 ? 'That was your last recovery code' : '${pluralize(left, 'recovery code')} left',
          description: 'Make new ones in Account → Sign-in and security.',
        );
      }
      showSuccessFrame(overlay, reduced: reduced);
      // Signed in: the router sends the account to its home.
    } on ApiError catch (error) {
      if (!mounted) return;
      Haptics.error();
      setState(() {
        _error = error.message;
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
  Widget build(BuildContext context) {
    final recovery = _usingRecovery;
    return AuthScaffold(
      back: true,
      title: _challenge.method == 'email_verification' ? 'Confirm your email' : (recovery ? 'Use a recovery code' : 'Enter your code'),
      subtitle: recovery
          ? 'Enter one of the recovery codes you saved when you set up your authenticator app. Each code works once.'
          : switch (_challenge.method) {
              'authenticator' => 'Open your authenticator app and type the 6-digit code.',
              'email_verification' =>
                "We've sent a 6-digit code to ${_challenge.emailHint ?? 'your email'}. Enter it to confirm the address; you only need to do this once.",
              _ => "We've emailed you a 6-digit code. It expires in a few minutes.",
            },
      children: [
        if (_note != null && _error == null && !recovery) PbBanner(tone: BannerTone.success, text: _note!),
        if (recovery)
          Shake(
            trigger: _shake,
            child: PbTextField(
              key: const ValueKey('recovery-code'),
              label: 'Recovery code',
              controller: _recoveryCode,
              placeholder: 'XXXXX-XXXXX',
              mono: true,
              autofocus: true,
              keyboardType: TextInputType.visiblePassword,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: const [RecoveryCodeFormatter()],
              textInputAction: TextInputAction.go,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submitRecovery(),
            ),
          )
        else
          Shake(
            trigger: _shake,
            child: CodeInput(value: _code, onChanged: (value) => setState(() => _code = value), onComplete: _submit, error: _error != null, autofocus: true),
          ),
        if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
        if (recovery)
          PbButton(
            label: 'Verify',
            size: ButtonSize.lg,
            fullWidth: true,
            loading: _busy,
            onPressed: _recoveryCode.text.replaceAll('-', '').length == 10 ? _submitRecovery : null,
          )
        else
          PbButton(label: 'Verify', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _code.length == 6 ? _submit : null),
        if (_challenge.method == 'authenticator')
          PbButton(
            label: recovery ? 'Use the authenticator app instead' : "Can't use your app? Use a recovery code",
            icon: recovery ? LucideIcons.smartphone : LucideIcons.life_buoy,
            variant: ButtonVariant.plain,
            fullWidth: true,
            onPressed: _busy ? null : _toggleRecovery,
          ),
        PbButton(label: 'Back to sign in', variant: ButtonVariant.plain, fullWidth: true, onPressed: () => context.canPop() ? context.pop() : context.go('/login')),
      ],
    );
  }
}

/// A recovery code as it's typed or pasted: capitals and digits only, a dash after the fifth ("abcde fghij" →
/// "ABCDE-FGHIJ"), at most ten characters.
class RecoveryCodeFormatter extends TextInputFormatter {
  const RecoveryCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = formatRecoveryCode(newValue.text);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
