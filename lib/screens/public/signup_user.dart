import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../features/auth/auth_api.dart';
import '../../features/auth/google_sign_in.dart';
import '../../features/auth/signup_location.dart';
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';
import 'alternative_sign_in.dart';
import 'auth_motion.dart';
import 'auth_scaffold.dart';
import 'auth_success.dart';
import 'signup_email.dart';
import 'signup_select.dart' show GoogleSignupNotice;

/// What each step asks for, in order: at most two rows of fields, so none scrolls even with the keyboard open.
const _stepFields = [
  ['first_name', 'last_name', 'email'],
  ['username', 'password'],
  ['phone', 'address'],
  ['city', 'pincode', 'state'],
];

/// Customer sign-up in four short steps (name and email, sign-in details, phone and street, city); signs you straight in afterwards.
/// A refused step shakes and scrolls to the first field to fix; a new account gets the success frame.
///
/// With Google (owner decision 6): "Sign up with Google" at the top of step 1, or a Google account from the sign-in
/// screen that PrintBot doesn't know. The email comes from the Google account and is asked for only when Google doesn't vouch
/// for it (then it is proven with our own code); the rest is typed here, there is no password (the account signs in with
/// Google), and the form goes to `POST /auth/google/signup/user` with the Google sign-up token.
class SignupUserScreen extends ConsumerStatefulWidget {
  const SignupUserScreen({super.key});

  @override
  ConsumerState<SignupUserScreen> createState() => _SignupUserScreenState();
}

class _SignupUserScreenState extends ConsumerState<SignupUserScreen> {
  final _fields = {for (final key in [for (final step in _stepFields) ...step]) key: TextEditingController()};
  final _keys = {for (final key in [for (final step in _stepFields) ...step]) key: GlobalKey()};
  final _focus = {for (final step in _stepFields) for (final key in step) key: FocusNode()};
  final _bannerKey = GlobalKey();
  int _step = 0;
  Map<String, String> _errors = {};
  bool _locating = false, _busy = false;
  int _shake = 0;

  /// The Google sign-up this form is finishing (null: a password sign-up), read at each build.
  PendingGoogleSignup? _google;

  /// The Google sign-up whose address the form already has.
  String? _emailFrom;

  /// This form was finishing a Google sign-up: if it's no longer there when the form is sent, say why.
  bool _wasGoogle = false;

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _form => {for (final entry in _fields.entries) entry.key: entry.value.text};

  void _changed(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  List<FieldRules> get _rules => [...(_google != null ? userStepOneGoogle : userStepOne), ...userStepTwo];

  /// Runs a step's checks; on a refusal: the messages, a warning haptic, a shake and the first field to fix in view.
  bool _validate(int step) {
    final errors = validate([for (final rule in _rules) if (_stepFields[step].contains(rule.field)) rule], _form);
    setState(() {
      _errors = errors;
      if (errors.isNotEmpty) _shake++;
    });
    if (errors.isEmpty) return true;
    Haptics.warning();
    revealAboveSoon(_keys[_stepFields[step].firstWhere(errors.containsKey)]!);
    return false;
  }

  /// The Google account's address goes into the form once; one Google doesn't vouch for can still be changed.
  void _takeEmail(PendingGoogleSignup google) {
    if (_emailFrom == google.token) return;
    _emailFrom = google.token;
    if (google.email case final email?) _fields['email']!.text = email;
  }

  void _next() {
    if (!_validate(_step)) return;
    final username = _fields['username']!;
    if (username.text.isEmpty) username.text = suggestUsername(_fields['email']!.text);
    _goTo(_step + 1);
  }

  /// Back goes to the step before, not out of the screen with everything typed so far.
  void _goTo(int step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _errors = {};
      _step = step;
    });
  }

  void _formError(String message) {
    setState(() => _errors = {'form': message});
    revealAboveSoon(_bannerKey);
  }

  Future<void> _fillFromLocation() async {
    setState(() => _locating = true);
    try {
      final access = await requestLocationAccess();
      if (!mounted) return;
      if (access != LocationAccess.granted) {
        _formError('Location is off. Type your address instead.');
        return;
      }
      final position = await currentPosition(high: false);
      final place = await reverseGeocode(position.latitude, position.longitude);
      if (!mounted) return;
      if (place == null) {
        _formError("We couldn't read your address. Please type it.");
        return;
      }
      final address = [place.name, place.street, place.district].where((part) => part != null && part.isNotEmpty).join(', ');
      if (address.isNotEmpty) _fields['address']!.text = address;
      final city = place.city ?? place.subregion;
      if (city != null) _fields['city']!.text = city;
      if (place.region != null) _fields['state']!.text = place.region!;
      if (place.postalCode != null) _fields['pincode']!.text = place.postalCode!;
      setState(() => _errors = {});
      Haptics.success();
    } catch (_) {
      if (mounted) _formError("We couldn't find your location. Please type your address.");
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Every step again before sending: a Google sign-up that ended meanwhile ("Use a password instead", or its 30 minutes
  /// ran out) leaves a form without a password.
  bool _allStillValid() {
    final errors = validate(_rules, _form);
    if (errors.isEmpty) return true;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = _stepFields.indexWhere((fields) => fields.any(errors.containsKey));
      _errors = {
        ...errors,
        if (_wasGoogle && _google == null) 'form': 'Your Google sign-up has ended. Choose a password, or go back and sign up with Google again.',
      };
      _shake++;
    });
    Haptics.warning();
    return false;
  }

  Future<void> _create() async {
    if (_busy || !_validate(_stepFields.length - 1) || !_allStillValid()) return;
    final payload = userSignupPayload(_form);
    final google = _google;
    setState(() => _busy = true);
    try {
      // The email is proven first (by Google, or a code sent to it): no account is created without that.
      final email = payload['email']! as String;
      final proven = google?.provenEmail != null;
      final token = proven ? null : await verifySignupEmail(context, ref, email);
      if ((token == null && !proven) || !mounted) return;
      if (google != null) {
        await _createWithGoogle(payload, google, emailToken: token);
        return;
      }
      await ref.read(authApiProvider).signupUser({...payload, 'email_verification_token': token!});
      forgetVerifiedSignupEmail(email);
      if (!mounted) return;
      // Sign straight in with the same credentials.
      await signInAfterSignup(
        context,
        ref,
        username: payload['username']! as String,
        password: payload['password']! as String,
        welcomeTitle: 'Welcome, ${payload['first_name']}',
        fallbackTitle: 'Account created',
      );
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _errors = {'form': error.message};
        _shake++;
      });
      revealAboveSoon(_bannerKey);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// `POST /auth/google/signup/user`: the account is made and signed in (no password to sign in with).
  Future<void> _createWithGoogle(Map<String, Object> payload, PendingGoogleSignup google, {required String? emailToken}) async {
    final email = payload['email']! as String;
    final router = GoRouter.of(context);
    try {
      final result = await ref.read(sessionProvider.notifier).signUpWithGoogle(shop: false, payload: googleSignupPayload(payload, googleToken: google.token, emailToken: emailToken));
      forgetVerifiedSignupEmail(email);
      ref.read(googleSignupProvider.notifier).cancel();
      if (result is TwoFactorRequired) {
        router.push('/two-factor', extra: result);
        return;
      }
      Toasts.success('Welcome, ${payload['first_name']}');
      // Signed in: the router sends the account to its home.
    } on ApiError catch (error) {
      if (error.reason == accountCreated) {
        forgetVerifiedSignupEmail(email);
        ref.read(googleSignupProvider.notifier).cancel();
        Toasts.info('Your account is ready', description: 'Sign in with Google to continue.');
        router.go('/login');
        return;
      }
      // The sign-up token is used, unknown or too old: back to the first step without Google.
      if (error.reason == 'GOOGLE_SIGNUP_EXPIRED' && mounted) {
        ref.read(googleSignupProvider.notifier).cancel();
        setState(() => _step = 0);
      }
      rethrow;
    }
  }

  Widget _field(
    String key,
    String label, {
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
    TextCapitalization capitalization = TextCapitalization.sentences,
    String? placeholder,
    String? hint,
    bool password = false,
    int? maxLength,
    String? next,
    VoidCallback? onSubmit,
  }) =>
      KeyedSubtree(
        key: _keys[key],
        child: PbTextField(
          label: label,
          controller: _fields[key]!,
          focusNode: _focus[key],
          keyboardType: keyboardType,
          autofillHints: autofillHints,
          textCapitalization: password ? TextCapitalization.none : capitalization,
          placeholder: placeholder,
          hint: hint,
          password: password,
          maxLength: maxLength,
          textInputAction: next != null || onSubmit != null ? TextInputAction.next : null,
          onSubmitted: next != null ? (_) => _focus[next]?.requestFocus() : (onSubmit != null ? (_) => onSubmit() : null),
          onChanged: (_) => _changed(key),
          error: _errors[key],
        ),
      );

  /// Name and email, or Google.
  List<Widget> _about() => [
        if (_google == null && alternativeSignInShown(ref, passkey: false))
          WhileNotTyping(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AlternativeSignIn(
                passkey: false,
                googleLabel: 'Sign up with Google',
                divider: null,
                welcome: 'Welcome back',
                onGoogleSignup: (pending) {
                  ref.read(googleSignupProvider.notifier).start(pending);
                  setState(() => _errors = {});
                },
              ),
              const SizedBox(height: 14),
              const OrRule(label: 'or sign up with your email'),
            ]),
          ),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _field('first_name', 'First name', capitalization: TextCapitalization.words, autofillHints: const [AutofillHints.givenName], next: 'last_name')),
          const SizedBox(width: 12),
          Expanded(child: _field('last_name', 'Last name', capitalization: TextCapitalization.words, autofillHints: const [AutofillHints.familyName], next: _google?.provenEmail == null ? 'email' : null, onSubmit: _google?.provenEmail == null ? null : _next)),
        ]),
        if (_google?.provenEmail == null) _field('email', 'Email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.email], onSubmit: _next),
      ];

  List<Widget> _details() => [
        _field(
          'username',
          'Username',
          capitalization: TextCapitalization.none,
          autofillHints: const [AutofillHints.username],
          next: _google == null ? 'password' : null,
          onSubmit: _google == null ? null : _next,
        ),
        if (_google == null) _field('password', 'Password', password: true, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.', onSubmit: _next),
      ];

  List<Widget> _reach() => [
        _field(
          'phone',
          'Phone',
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          placeholder: '+91 98765 43210',
          next: 'address',
        ),
        _field('address', 'Area / street', autofillHints: const [AutofillHints.fullStreetAddress], onSubmit: _next),
        WhileNotTyping(
          child: PbButton(
            label: _locating ? 'Finding you…' : 'Use my current location',
            icon: LucideIcons.locate_fixed,
            variant: ButtonVariant.secondary,
            loading: _locating,
            fullWidth: true,
            onPressed: _fillFromLocation,
          ),
        ),
      ];

  List<Widget> _city() => [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _field('city', 'City', autofillHints: const [AutofillHints.addressCity], next: 'pincode')),
          const SizedBox(width: 12),
          Expanded(child: _field('pincode', 'Pincode', keyboardType: TextInputType.number, autofillHints: const [AutofillHints.postalCode], maxLength: 6, next: 'state')),
        ]),
        _field('state', 'State', autofillHints: const [AutofillHints.addressState]),
      ];

  @override
  Widget build(BuildContext context) {
    _google = freshGoogleSignup(ref);
    if (_google case final google?) {
      _wasGoogle = true;
      _takeEmail(google);
    }
    final first = _step == 0;
    final last = _step == _stepFields.length - 1;
    final formError = _errors['form'];
    return PopScope(
      canPop: first,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goTo(_step - 1);
      },
      child: AuthScaffold(
        back: true,
        onBack: first ? null : () => _goTo(_step - 1),
        title: const ['Create your account', 'Sign-in details', 'Phone and address', 'Almost done'][_step],
        subtitle: const ['It takes less than a minute.', 'You can sign in with your username or email.', 'So shops nearby can help you.', 'Which city are you in?'][_step],
        progress: (_step + 1, _stepFields.length),
        agreeing: 'By signing up',
        children: [
          // A refusal (checks or the API) shakes the form, message included.
          Shake(
            trigger: _shake,
            child: Builder(
              builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                if (_google != null && _step < 2) WhileNotTyping(child: GoogleSignupNotice(email: _google?.provenEmail, onCancel: () => ref.read(googleSignupProvider.notifier).cancel())),
                if (formError != null) KeyedSubtree(key: _bannerKey, child: PbBanner(tone: BannerTone.danger, text: formError)),
                StepSwitcher(
                  key: const ValueKey('steps'),
                  step: _step,
                  child: AutofillGroup(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([_about, _details, _reach, _city][_step](), AuthFrame.gapOf(context))),
                  ),
                ),
              ], AuthFrame.gapOf(context))),
            ),
          ),
          PbButton(label: last ? 'Create account' : 'Continue', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: last ? _create : _next),
        ],
      ),
    );
  }
}
