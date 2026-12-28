import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/auth_api.dart';
import '../../features/auth/google_sign_in.dart';
import '../../features/auth/signup_location.dart';
import '../../features/auth/signup_rules.dart';
import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../features/device/app_settings.dart';
import '../../ui/ui.dart';
import 'alternative_sign_in.dart';
import 'auth_art.dart';
import 'auth_motion.dart';
import 'auth_scaffold.dart';
import 'auth_success.dart';
import 'signup_email.dart';
import 'signup_select.dart' show GoogleSignupNotice;

/// The steps, with what each asks for: at most two rows of fields, so none scrolls even with the keyboard open. [contact] only when
/// customers reach the shop on another phone or email than its owner's.
enum _Step {
  owner('Register your shop', 'Get orders from customers nearby.', ['first_name', 'last_name', 'email']),
  details('Sign-in details', 'You can sign in with your username or email.', ['username', 'password']),
  shop('Your shop', 'Customers see the registered name.', ['business_legal_name', 'phone']),
  contact('Contact for customers', 'How customers reach your shop.', ['phone_contact', 'email_contact']),
  location('Shop location', 'So customers get exact directions.', []),
  address('Shop address', 'Where customers collect their prints.', ['address_line_1', 'address_line_2']),
  city('Shop city', 'The rest of your shop address.', ['city', 'pincode', 'state']),
  payouts('Your payouts', 'How often should we pay you?', []),
  bank('Bank account', 'Where we pay you. Encrypted, and checked once by our team.', ['bank_account_holder_name', 'bank_account_number']),
  branch('Bank branch', 'The codes are on your cheque book or passbook.', ['bank_ifsc_code', 'bank_swift_code', 'bank_branch_address']),
  tax('Tax details', 'For your invoices and payouts.', ['gstin', 'pan_number']);

  const _Step(this.title, this.subtitle, this.fields);
  final String title, subtitle;
  final List<String> fields;
}

/// Shop owner sign-up in short steps ([_Step]), none of which scrolls. A refused step shakes and scrolls to the first field to fix; the shop's position comes
/// from the phone while standing in the shop; a registered shop is signed straight in with the success frame.
///
/// With Google (owner decision 6), as the customer form: "Sign up with Google" on the first step or a Google account
/// from the sign-in screen; the form takes the account's email from Google (and asks for it only when Google doesn't
/// vouch for it), there is no password, and it goes to `POST /auth/google/signup/vendor` with the Google sign-up token.
class SignupVendorScreen extends ConsumerStatefulWidget {
  const SignupVendorScreen({super.key});

  @override
  ConsumerState<SignupVendorScreen> createState() => _SignupVendorScreenState();
}

class _SignupVendorScreenState extends ConsumerState<SignupVendorScreen> {
  final _fields = {for (final key in vendorFields) key: TextEditingController()};
  final _keys = {for (final key in vendorFields) key: GlobalKey()};
  final _bannerKey = GlobalKey();
  _Step _step = _Step.owner;
  Map<String, String> _errors = {};
  ({double latitude, double longitude})? _location;
  bool _locating = false, _contactDifferent = false, _busy = false;
  int _payoutCycle = defaultPayoutCycle;
  int _shake = 0, _shakeLocation = 0;

  /// The Google sign-up this form is finishing (null: a password sign-up), read at each build.
  PendingGoogleSignup? _google;

  /// The Google sign-up whose address the form already has.
  String? _emailFrom;

  /// This form was finishing a Google sign-up: if it's no longer there when the form is sent, say why.
  bool _wasGoogle = false;

  List<_Step> get _steps => [for (final step in _Step.values) if (step != _Step.contact || _contactDifferent) step];
  List<FieldRules> get _rules => [...(_google != null ? ownerSchemaGoogle : ownerSchema), ...shopSchema, ...bankSchema];

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _form => {for (final entry in _fields.entries) entry.key: entry.value.text};
  TextEditingController _c(String key) => _fields[key]!;

  void _changed(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  /// Runs this step's checks; on a refusal: the messages, a warning haptic, a shake and the first field to fix in view.
  bool _check() {
    final values = vendorShopValues(_form, contactDifferent: _contactDifferent);
    final errors = validate([for (final rule in _rules) if (_step.fields.contains(rule.field)) rule], values);
    if (_step == _Step.location && _location == null) {
      setState(() => _errors = {'location': 'Tap “Use my current location” while you are at the shop.'});
      setState(() => _shakeLocation++);
      Haptics.warning();
      return false;
    }
    if (errors.isEmpty) return true;
    setState(() {
      _errors = errors;
      _shake++;
    });
    Haptics.warning();
    revealAboveSoon(_keys[_step.fields.firstWhere(errors.containsKey)]!);
    return false;
  }

  Future<void> _captureLocation() async {
    setState(() {
      _locating = true;
      _errors = {..._errors}..remove('location');
    });
    try {
      final access = await requestLocationAccess();
      if (!mounted) return;
      if (access != LocationAccess.granted) {
        setState(() => _errors = {..._errors, 'location': 'Allow location so customers can find your shop on the map.'});
        if (access == LocationAccess.deniedForever) {
          final open = await confirmAction(context, title: 'Location is off', message: 'Allow location for PrintBot in Settings.', confirmLabel: 'Open Settings');
          if (open) await openAppSettings();
        }
        return;
      }
      final position = await currentPosition(high: true);
      if (!mounted) return;
      setState(() => _location = position);
      Haptics.success();
      // Fills only the address fields still empty; a failed lookup leaves them for the owner to type (Expo).
      final place = await reverseGeocode(position.latitude, position.longitude).catchError((Object _) => null);
      if (place != null && mounted) {
        String or(String key, String? value) => _c(key).text.isNotEmpty ? _c(key).text : (value ?? '');
        _c('address_line_1').text = or('address_line_1', [place.name, place.street].where((part) => part != null && part.isNotEmpty).join(', '));
        _c('address_line_2').text = or('address_line_2', place.district);
        _c('city').text = or('city', place.city ?? place.subregion);
        _c('state').text = or('state', place.region);
        _c('pincode').text = or('pincode', place.postalCode);
      }
    } catch (_) {
      if (mounted) setState(() => _errors = {..._errors, 'location': "Couldn't get your location. Turn on location services and try again."});
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _next() {
    if (_busy || !_check()) return;
    if (_step == _Step.tax) {
      _submit();
      return;
    }
    if (_step == _Step.shop) {
      if (_c('bank_account_holder_name').text.isEmpty) _c('bank_account_holder_name').text = '${_c('first_name').text} ${_c('last_name').text}'.trim();
    }
    _goTo(_steps[_steps.indexOf(_step) + 1]);
  }

  void _goTo(_Step step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _errors = {};
      _step = step;
    });
  }

  /// Every step again before sending: a Google sign-up that ended meanwhile ("Use a password instead", or its 30 minutes
  /// ran out) leaves a form without a password.
  bool _allStillValid() {
    final errors = validate(_rules, vendorShopValues(_form, contactDifferent: _contactDifferent));
    if (errors.isEmpty) return true;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = _steps.firstWhere((step) => step.fields.any(errors.containsKey), orElse: () => _Step.shop);
      _errors = {
        ...errors,
        if (_wasGoogle && _google == null) 'form': 'Your Google sign-up has ended. Choose a password, or go back and sign up with Google again.',
      };
      _shake++;
    });
    Haptics.warning();
    return false;
  }

  Future<void> _submit() async {
    final location = _location;
    if (location == null || !_allStillValid()) return;
    final payload = vendorSignupPayload(_form, contactDifferent: _contactDifferent, payoutCycle: _payoutCycle, latitude: location.latitude, longitude: location.longitude);
    final google = _google;
    setState(() => _busy = true);
    try {
      // The email is proven first (by Google, or a code sent to it): no account is created without that.
      final email = payload['email']! as String;
      final proven = google?.provenEmail != null;
      final token = proven ? null : await verifySignupEmail(context, ref, email);
      if ((token == null && !proven) || !mounted) return;
      if (google != null) {
        await _registerWithGoogle(payload, google, emailToken: token);
        return;
      }
      await ref.read(authApiProvider).signupVendor({...payload, 'email_verification_token': token!});
      forgetVerifiedSignupEmail(email);
      if (!mounted) return;
      await signInAfterSignup(
        context,
        ref,
        username: payload['username']! as String,
        password: payload['password']! as String,
        welcomeTitle: 'Shop registered',
        welcomeDescription: "We'll review your details and switch on orders soon.",
        fallbackTitle: 'Shop registered',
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

  /// `POST /auth/google/signup/vendor`: the shop is registered and signed in (no password to sign in with).
  Future<void> _registerWithGoogle(Map<String, Object> payload, PendingGoogleSignup google, {required String? emailToken}) async {
    final email = payload['email']! as String;
    final router = GoRouter.of(context);
    try {
      final result = await ref.read(sessionProvider.notifier).signUpWithGoogle(shop: true, payload: googleSignupPayload(payload, googleToken: google.token, emailToken: emailToken));
      forgetVerifiedSignupEmail(email);
      ref.read(googleSignupProvider.notifier).cancel();
      if (result is TwoFactorRequired) {
        router.push('/two-factor', extra: result);
        return;
      }
      Toasts.success('Shop registered', description: "We'll review your details and switch on orders soon.");
      // Signed in: the router sends the shop to its board.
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
        setState(() => _step = _Step.owner);
      }
      rethrow;
    }
  }

  /// Back goes one step back, not out of the screen with everything typed so far.
  void _back() {
    if (_step == _Step.owner) {
      context.canPop() ? context.pop() : context.go('/signup');
    } else {
      _goTo(_steps[_steps.indexOf(_step) - 1]);
    }
  }

  Widget _field(
    String key,
    String label, {
    TextInputType? keyboardType,
    Iterable<String>? autofillHints,
    TextCapitalization capitalization = TextCapitalization.sentences,
    String? hint,
    IconData? icon,
    IconGlyph? glyph,
    bool password = false,
    bool upperCase = false,
    int? maxLength,
  }) =>
      KeyedSubtree(
        key: _keys[key],
        child: PbTextField(
          label: label,
          controller: _c(key),
          icon: icon,
          glyph: glyph,
          keyboardType: keyboardType,
          autofillHints: autofillHints,
          textCapitalization: password ? TextCapitalization.none : (upperCase ? TextCapitalization.characters : capitalization),
          inputFormatters: upperCase ? const [UpperCaseFormatter()] : null,
          hint: hint,
          password: password,
          maxLength: maxLength,
          onChanged: (_) => _changed(key),
          error: _errors[key],
        ),
      );

  Widget _pair(Widget left, Widget right) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: left), const SizedBox(width: 12), Expanded(child: right)]);

  List<Widget> _owner() => [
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
        _pair(
          _field('first_name', 'First name', capitalization: TextCapitalization.words, autofillHints: const [AutofillHints.givenName]),
          _field('last_name', 'Last name', capitalization: TextCapitalization.words, autofillHints: const [AutofillHints.familyName]),
        ),
        if (_google?.provenEmail == null) _field('email', 'Email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.email]),
      ];

  List<Widget> _details() => [
        _field('username', 'Username', capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.username]),
        if (_google == null) _field('password', 'Password', password: true, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.'),
      ];

  List<Widget> _shop() => [
        _field('business_legal_name', 'Shop name', glyph: building2Glyph, capitalization: TextCapitalization.words),
        _field('phone', 'Phone', keyboardType: TextInputType.phone, autofillHints: const [AutofillHints.telephoneNumber], hint: _contactDifferent ? 'For us to reach you.' : 'Customers can call this number.'),
        WhileNotTyping(child: Row(children: [
          const Expanded(child: ExcludeSemantics(child: PbText('Different phone or email for customers', variant: TextVariant.callout))),
          PbSwitch(value: _contactDifferent, semanticLabel: 'Different phone or email for customers', onChanged: (value) => setState(() => _contactDifferent = value)),
        ])),
      ];

  List<Widget> _contact() => [
        _field('phone_contact', 'Phone for customers', keyboardType: TextInputType.phone, hint: 'Leave one empty to use your own.'),
        _field('email_contact', 'Email for customers', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none),
      ];

  List<Widget> _place(Palette p) {
    final location = _location;
    final saved = location != null;
    return [
      Shake(
        trigger: _shakeLocation,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.sheet),
          curve: Motion.ease,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: saved ? p.successSubtle : p.accentSubtle, borderRadius: BorderRadius.circular(context.radii.card)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            Row(children: [
              AnimatedSwitcher(
                duration: Motion.of(context, const Duration(milliseconds: 220)),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: Tween<double>(begin: 0.7, end: 1).animate(animation), child: child),
                ),
                child: IconTile(
                  saved ? LucideIcons.circle_check : LucideIcons.map_pin,
                  key: ValueKey(saved),
                  tone: saved ? TileTone.success : TileTone.brand,
                  background: p.surface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: PbText(saved ? 'Shop location saved' : 'Put your shop on the map', variant: TextVariant.headline)),
            ]),
            PbText(
              saved ? '${location.latitude.toStringAsFixed(5)}, ${location.longitude.toStringAsFixed(5)}' : 'Stand inside your shop and tap the button so customers get exact directions.',
              variant: TextVariant.subhead,
              tone: TextTone.textSecondary,
              tabular: saved,
            ),
            PbButton(
              label: saved ? 'Update location' : 'Use my current location',
              icon: LucideIcons.locate_fixed,
              variant: saved ? ButtonVariant.secondary : ButtonVariant.primary,
              loading: _locating,
              onPressed: _captureLocation,
            ),
            if (_errors['location'] != null)
              FadeSlideIn(child: Semantics(liveRegion: true, child: PbText(_errors['location']!, variant: TextVariant.footnote, tone: TextTone.dangerText))),
          ], 12)),
        ),
      ),
    ];
  }

  List<Widget> _address() => [
        _field('address_line_1', 'Shop address', autofillHints: const [AutofillHints.streetAddressLine1]),
        _field('address_line_2', 'Landmark / area (optional)', autofillHints: const [AutofillHints.streetAddressLine2]),
      ];

  List<Widget> _city() => [
        _pair(
          _field('city', 'City', autofillHints: const [AutofillHints.addressCity]),
          _field('pincode', 'Pincode', keyboardType: TextInputType.number, autofillHints: const [AutofillHints.postalCode], maxLength: 6),
        ),
        _field('state', 'State', autofillHints: const [AutofillHints.addressState]),
      ];

  List<Widget> _payouts() => [
        PayoutCycleOptions(inset: false, value: _payoutCycle, onChanged: (cycle) => setState(() => _payoutCycle = cycle)),
        PbButton(
          label: 'How fees work',
          icon: LucideIcons.calculator,
          variant: ButtonVariant.secondary,
          fullWidth: true,
          semanticHint: 'Opens a price calculator',
          onPressed: () => showFeeCalculatorSheet(context, cycle: _payoutCycle),
        ),
        const PbText('You can change this later in Settings.', variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center),
      ];

  List<Widget> _bank() => [
        _field('bank_account_holder_name', 'Account holder name', capitalization: TextCapitalization.words),
        _field('bank_account_number', 'Account number', keyboardType: TextInputType.number),
      ];

  List<Widget> _branch() => [
        _pair(
          _field('bank_ifsc_code', 'IFSC', upperCase: true, maxLength: 11),
          _field('bank_swift_code', 'SWIFT (optional)', upperCase: true, maxLength: 11),
        ),
        _field('bank_branch_address', 'Branch address'),
      ];

  List<Widget> _tax() => [
        _field('gstin', 'GSTIN', upperCase: true, maxLength: 15),
        _field('pan_number', 'PAN', upperCase: true, maxLength: 10),
        const WhileNotTyping(child: PbBanner(tone: BannerTone.info, text: 'Your bank and tax details are encrypted and only used for payouts and verification.')),
      ];

  @override
  Widget build(BuildContext context) {
    _google = freshGoogleSignup(ref);
    if (_google case final google?) {
      _wasGoogle = true;
      // The Google account's address goes into the form once; one Google doesn't vouch for can still be changed.
      if (_emailFrom != google.token) {
        _emailFrom = google.token;
        if (google.email case final email?) _c('email').text = email;
      }
    }
    final p = context.pb;
    // Loaded from the start so the payout step has its rates ready.
    ref.watch(feesProvider);
    final formError = _errors['form'];
    final steps = _steps;
    final last = _step == _Step.tax;
    final body = switch (_step) {
      _Step.owner => _owner(),
      _Step.details => _details(),
      _Step.shop => _shop(),
      _Step.contact => _contact(),
      _Step.location => _place(p),
      _Step.address => _address(),
      _Step.city => _city(),
      _Step.payouts => _payouts(),
      _Step.bank => _bank(),
      _Step.branch => _branch(),
      _Step.tax => _tax(),
    };
    return PopScope(
      canPop: _step == _Step.owner,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: AuthScaffold(
      scene: AuthScene.shop,
        back: true,
        onBack: _back,
        title: _step.title,
        subtitle: _step.subtitle,
        progress: (steps.indexOf(_step) + 1, steps.length),
        agreeing: 'By signing up',
        children: [
          // A refusal (checks or the API) shakes the form, message included.
          Shake(
            trigger: _shake,
            child: Builder(
              builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                if (_google != null && (_step == _Step.owner || _step == _Step.details))
                  WhileNotTyping(child: GoogleSignupNotice(email: _google?.provenEmail, onCancel: () => ref.read(googleSignupProvider.notifier).cancel())),
                if (formError != null) KeyedSubtree(key: _bannerKey, child: PbBanner(tone: BannerTone.danger, text: formError)),
                StepSwitcher(
                  key: const ValueKey('steps'),
                  step: _step.index,
                  child: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(body, AuthFrame.gapOf(context)))),
                ),
              ], AuthFrame.gapOf(context))),
            ),
          ),
          PbButton(label: last ? 'Register shop' : 'Continue', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _next),
        ],
      ),
    );
  }
}
