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

const _stepOneFields = ['first_name', 'last_name', 'email', 'phone', 'password'];
const _stepTwoFields = ['username', 'address', 'city', 'pincode', 'state'];

/// Customer sign-up in two short steps (expoPrintbotApp app/(public)/signupUser.tsx); signs you straight in afterwards.
/// A refused step shakes and scrolls to the first field to fix; a new account gets the success frame.
///
/// With Google (owner decision 6): "Sign up with Google" at the top of step 1, or a Google account from the sign-in
/// screen that PrintBot doesn't know. Google only proves who the person is: every field is still typed here, nothing is
/// filled in from Google, and there is no password (the account signs in with Google). The email is still proven with
/// our own code, and the form goes to `POST /auth/google/signup/user` with the Google sign-up token.
class SignupUserScreen extends ConsumerStatefulWidget {
  const SignupUserScreen({super.key});

  @override
  ConsumerState<SignupUserScreen> createState() => _SignupUserScreenState();
}

class _SignupUserScreenState extends ConsumerState<SignupUserScreen> {
  final _fields = {for (final key in [..._stepOneFields, ..._stepTwoFields]) key: TextEditingController()};
  final _keys = {for (final key in [..._stepOneFields, ..._stepTwoFields]) key: GlobalKey()};
  final _focus = {for (final key in const ['last_name', 'email', 'phone', 'password']) key: FocusNode()};
  final _bannerKey = GlobalKey();
  int _step = 1;
  Map<String, String> _errors = {};
  bool _locating = false, _busy = false;
  int _shake = 0;

  /// The Google sign-up this form is finishing (null: a password sign-up), read at each build.
  PendingGoogleSignup? _google;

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

  /// Runs a step's checks; on a refusal: the messages, a warning haptic, a shake and the first field to fix in view.
  bool _validate(List<FieldRules> schema, List<String> order) {
    final errors = validate(schema, _form);
    if (errors.isEmpty) {
      setState(() => _errors = {});
      return true;
    }
    setState(() {
      _errors = errors;
      _shake++;
    });
    Haptics.warning();
    revealAboveSoon(_keys[order.firstWhere(errors.containsKey)]!);
    return false;
  }

  void _next() {
    if (!_validate(_google != null ? userStepOneGoogle : userStepOne, _stepOneFields)) return;
    final username = _fields['username']!;
    if (username.text.isEmpty) username.text = suggestUsername(_fields['email']!.text);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _step = 2);
  }

  /// Back goes to step 1, not out of the screen with everything typed so far.
  void _back() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _step = 1);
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

  /// Step 1 again before sending: a Google sign-up that ended meanwhile ("Use a password instead", or its 30 minutes
  /// ran out) leaves a form without a password.
  bool _stepOneStillValid() {
    final errors = validate(_google != null ? userStepOneGoogle : userStepOne, _form);
    if (errors.isEmpty) return true;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = 1;
      _errors = {
        ...errors,
        if (_wasGoogle && _google == null) 'form': 'Your Google sign-up has ended. Choose a password, or sign up with Google again.',
      };
      _shake++;
    });
    Haptics.warning();
    return false;
  }

  Future<void> _create() async {
    if (_busy || !_validate(userStepTwo, _stepTwoFields) || !_stepOneStillValid()) return;
    final payload = userSignupPayload(_form);
    final google = _google;
    setState(() => _busy = true);
    try {
      // The email is proven first (a code sent to it): no account is created without that.
      final email = payload['email']! as String;
      final token = await verifySignupEmail(context, ref, email);
      if (token == null || !mounted) return;
      if (google != null) {
        await _createWithGoogle(payload, google, emailToken: token);
        return;
      }
      await ref.read(authApiProvider).signupUser({...payload, 'email_verification_token': token});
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
  Future<void> _createWithGoogle(Map<String, Object> payload, PendingGoogleSignup google, {required String emailToken}) async {
    final email = payload['email']! as String;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final reduced = Motion.reduced(context);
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
      showSuccessFrame(overlay, reduced: reduced);
      // Signed in: the router sends the account to its home.
    } on ApiError catch (error) {
      // The sign-up token is used, unknown or too old: back to step 1 without Google.
      if (error.reason == 'GOOGLE_SIGNUP_EXPIRED' && mounted) {
        ref.read(googleSignupProvider.notifier).cancel();
        setState(() => _step = 1);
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

  Widget _stepOne() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        // Google only proves who you are: the form below is still yours to fill in.
        if (_google == null && alternativeSignInShown(ref, passkey: false))
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
            const SizedBox(height: 16),
            const OrRule(label: 'or sign up with your email'),
          ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _field('first_name', 'First name', autofillHints: const [AutofillHints.givenName], next: 'last_name')),
          const SizedBox(width: 12),
          Expanded(child: _field('last_name', 'Last name', autofillHints: const [AutofillHints.familyName], next: 'email')),
        ]),
        _field('email', 'Email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.email], next: 'phone'),
        _field(
          'phone',
          'Phone',
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          placeholder: '+91 98765 43210',
          hint: 'For shop updates about your order.',
          next: _google == null ? 'password' : null,
          onSubmit: _google == null ? null : _next,
        ),
        if (_google == null) _field('password', 'Password', password: true, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.', onSubmit: _next),
        PbButton(label: 'Continue', size: ButtonSize.lg, fullWidth: true, onPressed: _next),
      ], 16));

  Widget _stepTwo() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        _field(
          'username',
          'Username',
          capitalization: TextCapitalization.none,
          autofillHints: const [AutofillHints.username],
          hint: 'You can sign in with this or your email.',
        ),
        PbButton(
          label: _locating ? 'Finding you…' : 'Use my current location',
          icon: LucideIcons.locate_fixed,
          variant: ButtonVariant.secondary,
          loading: _locating,
          fullWidth: true,
          onPressed: _fillFromLocation,
        ),
        _field('address', 'Area / street', autofillHints: const [AutofillHints.fullStreetAddress]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _field('city', 'City', autofillHints: const [AutofillHints.addressCity])),
          const SizedBox(width: 12),
          Expanded(child: _field('pincode', 'Pincode', keyboardType: TextInputType.number, autofillHints: const [AutofillHints.postalCode], maxLength: 6)),
        ]),
        _field('state', 'State', autofillHints: const [AutofillHints.addressState]),
        PbButton(label: 'Create account', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _create),
      ], 16));

  @override
  Widget build(BuildContext context) {
    _google = freshGoogleSignup(ref);
    if (_google != null) _wasGoogle = true;
    final first = _step == 1;
    final formError = _errors['form'];
    return PopScope(
      canPop: first,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: AuthScaffold(
        back: true,
        onBack: first ? null : _back,
        title: first ? 'Create your account' : 'Almost done',
        subtitle: first ? 'It takes less than a minute.' : 'Your address helps shops reach you about pickups.',
        step: 'Step $_step of 2',
        progress: (_step, 2),
        footer: const [LegalNote()],
        children: [
          // A refusal (checks or the API) shakes the form, message included.
          Shake(
            trigger: _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (_google != null) GoogleSignupNotice(onCancel: () => ref.read(googleSignupProvider.notifier).cancel()),
              if (formError != null) KeyedSubtree(key: _bannerKey, child: PbBanner(tone: first ? BannerTone.danger : BannerTone.warning, text: formError)),
              StepSwitcher(step: _step, child: AutofillGroup(child: first ? _stepOne() : _stepTwo())),
            ], 16)),
          ),
        ],
      ),
    );
  }
}
