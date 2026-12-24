import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../features/auth/auth_api.dart';
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';
import 'auth_art.dart';
import 'auth_scaffold.dart';

/// Forgot password (expoPrintbotApp app/(public)/requestResetPassword.tsx): the account's email, then "Check your
/// email" with the way on to entering the code. The two states cross-fade.
class RequestResetScreen extends ConsumerStatefulWidget {
  const RequestResetScreen({super.key});

  @override
  ConsumerState<RequestResetScreen> createState() => _RequestResetScreenState();
}

class _RequestResetScreenState extends ConsumerState<RequestResetScreen> {
  final _email = TextEditingController();
  String? _error;
  bool _busy = false, _sent = false;
  int _shake = 0;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final problem = requestResetError(_email.text);
    if (problem != null) {
      setState(() {
        _error = problem;
        _shake++;
      });
      Haptics.warning();
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      // The API answers the same way whether or not the account exists.
      await ref.read(authApiProvider).requestPasswordReset(_email.text.trim());
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _sent = true);
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = _email.text.trim();
    return AuthScaffold(
      scene: AuthScene.security,
      back: true,
      keepSubtitle: true,
      title: _sent ? 'Check your email' : 'Reset your password',
      subtitle: _sent ? "If $email has an account, we've sent a reset code. Check spam too." : "We'll email you a code to set a new one.",
      children: [
        SmoothSwitcher(
          child: _sent
              ? Column(
                  key: const ValueKey('sent'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PbButton(
                      label: 'Enter reset code',
                      size: ButtonSize.lg,
                      fullWidth: true,
                      onPressed: () => context.push('/reset-password', extra: email),
                    ),
                    const SizedBox(height: 16),
                    PbButton(label: 'Send again', variant: ButtonVariant.plain, fullWidth: true, onPressed: () => setState(() => _sent = false)),
                  ],
                )
              : Shake(
                  key: const ValueKey('form'),
                  trigger: _shake,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: spaced([
                      if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
                      PbTextField(
                        label: 'Email',
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submit(),
                        onChanged: (_) => _error == null ? null : setState(() => _error = null),
                      ),
                      PbButton(label: 'Send code', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _submit),
                    ], 16),
                  ),
                ),
        ),
      ],
    );
  }
}
