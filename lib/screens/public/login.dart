import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/biometrics.dart';
import '../../core/auth/session.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/google_sign_in.dart';
import '../../ui/ui.dart';
import 'alternative_sign_in.dart';
import 'auth_scaffold.dart';

/// Sign in (expoPrintbotApp app/(public)/login.tsx): the hero auth frame, email or username, password, "Forgot
/// password?", and the two-step code when the account has it. A refused sign-in shakes the form and says why.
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
  bool _busy = false, _unlocking = false, _autoPrompted = false;
  int _shake = 0;
  BiometricKind? _kind;

  @override
  void initState() {
    super.initState();
    ref.read(biometricsProvider.notifier).kind().then((kind) {
      if (mounted) setState(() => _kind = kind);
    });
  }

  /// Biometric unlock of the stored session (the Expo login's `canUnlock` branch).
  Future<void> _unlock() async {
    if (_unlocking) return;
    setState(() {
      _unlocking = true;
      _formError = null;
    });
    try {
      final message = await ref.read(sessionProvider.notifier).unlock();
      if (!mounted) return;
      if (message == null) {
        Haptics.success();
      } else if (message.isNotEmpty) {
        setState(() {
          _formError = message;
          _shake++;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _formError = 'Biometric unlock failed. Please sign in with your password.');
    } finally {
      if (mounted) setState(() => _unlocking = false);
    }
  }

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
        _formError = error.message.isNotEmpty ? error.message : "That email and password don't match. Try again.";
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final locked = session.status == SessionStatus.locked;
    if (locked && !_autoPrompted) {
      // Biometric unlock is on: offer it once at once (cancel leaves the form); its button stays under Sign in.
      _autoPrompted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    }
    return _passwordForm(context, locked: locked, name: locked ? session.firstName : '');
  }

  /// Email or username, password, Sign in; with biometric unlock on (`locked`: a stored session waits behind it) the
  /// unlock button follows under Sign in, and the header greets the account.
  Widget _passwordForm(BuildContext context, {required bool locked, required String name}) => AuthScaffold(
        hero: true,
        brandTitle: locked ? (name.isNotEmpty ? 'Welcome back, $name' : 'Welcome back') : null,
        brandSubtitle: locked ? 'Sign in to continue to PrintBot.' : null,
        title: 'Sign in',
        subtitle: locked
            ? 'Use your password, or ${_kind != null ? 'unlock with ${_kind!.name}' : 'unlock'} below.'
            : 'Welcome back. Use your email or username.',
        footer: [
          Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
            const PbText('New to PrintBot?', tone: TextTone.textSecondary),
            TextLink('Create an account', onPressed: () => context.push('/signup')),
          ]),
          const LegalNote(),
        ],
        children: [
          if (_formError != null) Shake(trigger: _shake, child: PbBanner(tone: BannerTone.danger, text: _formError!)),
          Shake(
            trigger: _formError == null ? _shake : null,
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                PbTextField(
                  label: 'Email or username',
                  controller: _username,
                  placeholder: 'you@example.com',
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username, AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => _passwordFocus.requestFocus(),
                  onChanged: (_) => _usernameError == null ? null : setState(() => _usernameError = null),
                  error: _usernameError,
                ),
                const SizedBox(height: 16),
                PbTextField(
                  label: 'Password',
                  controller: _password,
                  focusNode: _passwordFocus,
                  password: true,
                  placeholder: 'Your password',
                  autofillHints: const [AutofillHints.password],
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _signIn(),
                  onChanged: (_) => _passwordError == null ? null : setState(() => _passwordError = null),
                  error: _passwordError,
                ),
              ]),
            ),
          ),
          // "Forgot password?" in a 48 dp tap area (Android's minimum), its text 6 dp nearer the field than the form's
          // 16 dp rhythm, and Sign in where it would be under a 36 dp link: the link is drawn 12 dp up over the gap above
          // it, and the button follows 4 dp under its slot.
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Transform.translate(
              offset: const Offset(0, -12),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextLink('Forgot password?', variant: TextVariant.subheadStrong, onPressed: () => context.push('/forgot-password')),
              ),
            ),
            const SizedBox(height: 4),
            PbButton(label: 'Sign in', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _signIn),
          ]),
          if (locked) ...[
            const OrRule(),
            PbButton(
              label: _kind != null ? 'Unlock with ${_kind!.name}' : 'Unlock',
              icon: _kind?.face ?? false ? LucideIcons.scan_face : LucideIcons.fingerprint_pattern,
              variant: ButtonVariant.secondary,
              size: ButtonSize.lg,
              fullWidth: true,
              loading: _unlocking,
              onPressed: _busy ? null : _unlock,
            ),
          ],
          // A passkey or Google, when the server offers them (under the unlock button without a second "or").
          if (alternativeSignInShown(ref))
            AlternativeSignIn(
              divider: locked ? null : 'or',
              onGoogleSignup: (pending) {
                // A Google account PrintBot doesn't know: choose customer or shop, then fill in the sign-up form.
                ref.read(googleSignupProvider.notifier).start(pending);
                context.push('/signup');
              },
            ),
        ],
      );
}
