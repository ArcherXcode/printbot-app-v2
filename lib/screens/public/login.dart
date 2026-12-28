import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/google_sign_in.dart';
import '../../ui/ui.dart';
import 'alternative_sign_in.dart';
import 'auth_scaffold.dart';

/// Sign in, in one view: the hero auth frame, email or username, password, "Forgot password?", the other ways in, and
/// the two-step code when the account has it. A refused sign-in shakes the form and says why.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  String? _usernameError, _passwordError, _formError;
  bool _busy = false;
  int _shake = 0;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final username = _username.text.trim();
    final password = _password.text;
    setState(() {
      _usernameError = username.isEmpty ? 'Enter your email or username.' : null;
      _passwordError = password.isEmpty ? 'Enter your password.' : null;
      _formError = null;
    });
    if (_usernameError != null || _passwordError != null) {
      Haptics.warning();
      setState(() => _shake++);
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref.read(sessionProvider.notifier).signIn(username, password);
      if (!mounted) return;
      _password.clear();
      if (result is TwoFactorRequired) {
        context.push('/two-factor', extra: result);
        return;
      }
      Haptics.success();
      // Signed in: the router sends the account to its home.
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _formError = error.message.isNotEmpty && error.message != 'Invalid credentials' ? error.message : "That email and password don't match. Try again.";
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Email or username, password, Sign in; then a passkey or Google, when the server offers them.
  @override
  Widget build(BuildContext context) => AuthScaffold(
        title: 'Sign in',
        agreeing: 'By signing in',
        subtitle: 'Welcome back to PrintBot.',
        footer: [
          Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
            const PbText('New to PrintBot?', variant: TextVariant.callout, tone: TextTone.textSecondary),
            TextLink('Create an account', variant: TextVariant.calloutStrong, onPressed: () => context.push('/signup')),
          ]),
        ],
        children: [
          if (_formError != null) Shake(trigger: _shake, child: PbBanner(tone: BannerTone.danger, text: _formError!)),
          Shake(
            trigger: _formError == null ? _shake : null,
            child: AutofillGroup(
              child: Builder(
                builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  PbTextField(
                    label: 'Email or username',
                    hideLabel: true,
                    icon: LucideIcons.user,
                    controller: _username,
                    placeholder: 'Email or username',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.username, AutofillHints.email],
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _passwordFocus.requestFocus(),
                    onChanged: (_) => _usernameError == null ? null : setState(() => _usernameError = null),
                    error: _usernameError,
                  ),
                  SizedBox(height: AuthFrame.gapOf(context)),
                  PbTextField(
                    label: 'Password',
                    hideLabel: true,
                    icon: LucideIcons.lock,
                    controller: _password,
                    focusNode: _passwordFocus,
                    password: true,
                    placeholder: 'Password',
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => _signIn(),
                    onChanged: (_) => _passwordError == null ? null : setState(() => _passwordError = null),
                    error: _passwordError,
                  ),
                  // Its 48 dp tap area is close to the field and the button; the text sits in the middle.
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextLink('Forgot password?', variant: TextVariant.subheadStrong, onPressed: () => context.push('/forgot-password')),
                  ),
                  PbButton(label: 'Sign in', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _signIn),
                ]),
              ),
            ),
          ),
          if (alternativeSignInShown(ref))
            WhileNotTyping(
              child: AlternativeSignIn(
                sideBySide: true,
                divider: 'or continue with',
                onGoogleSignup: (pending) {
                  // A Google account PrintBot doesn't know: choose customer or shop, then fill in the sign-up form.
                  ref.read(googleSignupProvider.notifier).start(pending);
                  context.push('/signup');
                },
              ),
            ),
        ],
      );
}
