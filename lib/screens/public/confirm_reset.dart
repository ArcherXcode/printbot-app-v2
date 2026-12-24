import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/auth_api.dart';
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';
import 'auth_art.dart';
import 'auth_scaffold.dart';
import 'code_input.dart';

/// Set a new password (expoPrintbotApp app/(public)/confirmResetPassword.tsx): the emailed code in digit boxes and the
/// new password. Arriving from "Check your email" the address is known and shown; otherwise it is asked for. A refusal
/// shakes the form and says why; success goes back to Sign in with a toast.
class ConfirmResetScreen extends ConsumerStatefulWidget {
  const ConfirmResetScreen({super.key, this.email});
  final String? email;

  @override
  ConsumerState<ConfirmResetScreen> createState() => _ConfirmResetScreenState();
}

class _ConfirmResetScreenState extends ConsumerState<ConfirmResetScreen> {
  late final _email = TextEditingController(text: widget.email ?? '');
  final _password = TextEditingController();
  String _code = '';
  String? _error;
  bool _busy = false;
  int _shake = 0;

  /// Opened without an address: that is asked for first, on its own.
  late bool _knownEmail = (widget.email ?? '').isNotEmpty;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _refuse(String message) {
    setState(() {
      _error = message;
      _shake++;
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_knownEmail) {
      if (!RegExp(r'^\S+@\S+\.\S+$').hasMatch(_email.text.trim())) return _refuse('Enter your account email.');
      return setState(() {
        _error = null;
        _knownEmail = true;
      });
    }
    final problem = confirmResetError(email: _email.text, code: _code, password: _password.text);
    if (problem != null) return _refuse(problem);
    setState(() {
      _error = null;
      _busy = true;
    });
    final router = GoRouter.of(context);
    try {
      await ref.read(authApiProvider).confirmPasswordReset(email: _email.text.trim(), code: _code, password: _password.text);
      Toasts.success('Password changed', description: 'Sign in with your new password.');
      router.go('/login');
    } on ApiError catch (error) {
      if (mounted) _refuse(error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthScaffold(
      scene: AuthScene.security,
        back: true,
        title: 'Set a new password',
        subtitle: _knownEmail ? 'Enter the code we emailed you and choose a new password.' : 'Which email did we send the code to?',
        children: [
          Shake(
            trigger: _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
              if (!_knownEmail)
                PbTextField(label: 'Email', controller: _email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email])
              else ...[
                WhileNotTyping(child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Code sent to '),
                    TextSpan(text: _email.text, style: PbText.styleOf(context, TextVariant.subheadStrong)),
                  ]),
                  style: PbText.styleOf(context, TextVariant.subhead, color: context.pb.textTertiary),
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
                )),
              CodeInput(value: _code, onChanged: (value) => setState(() => _code = value), error: _error != null && _code.length < 6, label: 'Reset code'),
              PbTextField(
                label: 'New password',
                controller: _password,
                password: true,
                autofillHints: const [AutofillHints.newPassword],
                hint: 'At least 8 characters.',
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
              ],
            ], 16)),
          ),
          PbButton(label: _knownEmail ? 'Save new password' : 'Continue', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _submit),
        ],
      );
}
