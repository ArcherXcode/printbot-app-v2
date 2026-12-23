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
import 'auth_motion.dart';
import 'auth_scaffold.dart';
import 'auth_success.dart';
import 'signup_email.dart';
import 'signup_select.dart' show GoogleSignupNotice;

const _stepTitles = ['About you', 'Your shop', 'Payouts & tax'];

/// Shop owner sign-up in 3 short steps: owner → shop + location → payouts & tax (expoPrintbotApp
/// app/(public)/signupVendor.tsx). A refused step shakes and scrolls to the first field to fix; the shop's position comes
/// from the phone while standing in the shop; a registered shop is signed straight in with the success frame.
///
/// With Google (owner decision 6), as the customer form: "Sign up with Google" on the first step or a Google account
/// from the sign-in screen; every field is still typed here (nothing from Google), there is no password, and the form
/// goes to `POST /auth/google/signup/vendor` with the Google sign-up token and the email's verification token.
class SignupVendorScreen extends ConsumerStatefulWidget {
  const SignupVendorScreen({super.key});

  @override
  ConsumerState<SignupVendorScreen> createState() => _SignupVendorScreenState();
}

class _SignupVendorScreenState extends ConsumerState<SignupVendorScreen> {
  final _fields = {for (final key in vendorFields) key: TextEditingController()};
  final _keys = {for (final key in vendorFields) key: GlobalKey()};
  final _bannerKey = GlobalKey();
  final _locationKey = GlobalKey();
  int _step = 0;
  Map<String, String> _errors = {};
  ({double latitude, double longitude})? _location;
  bool _locating = false, _legalDifferent = false, _busy = false;
  int _payoutCycle = defaultPayoutCycle;
  int _shake = 0, _shakeLocation = 0;

  /// The Google sign-up this form is finishing (null: a password sign-up), read at each build.
  PendingGoogleSignup? _google;

  /// This form was finishing a Google sign-up: if it's no longer there when the form is sent, say why.
  bool _wasGoogle = false;

  List<FieldRules> get _ownerSchema => _google != null ? ownerSchemaGoogle : ownerSchema;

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

  /// Runs a step's checks; on a refusal: the messages, a warning haptic, a shake and the first field to fix in view.
  bool _check(List<FieldRules> schema, Map<String, String> values) {
    final errors = validate(schema, values);
    if (errors.isEmpty) return true;
    setState(() {
      _errors = errors;
      _shake++;
    });
    Haptics.warning();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The first refused field that is on screen (a hidden legal contact can't be scrolled to).
      for (final key in vendorFields) {
        final target = errors.containsKey(key) ? _keys[key]!.currentContext : null;
        if (target != null) return revealAbove(target);
      }
    });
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
    if (_busy) return;
    if (_step == 0) {
      if (!_check(_ownerSchema, _form)) return;
      if (_c('email_contact').text.isEmpty) _c('email_contact').text = _c('email').text;
      if (_c('phone_contact').text.isEmpty) _c('phone_contact').text = _c('phone').text;
      if (_c('bank_account_holder_name').text.isEmpty) _c('bank_account_holder_name').text = '${_c('first_name').text} ${_c('last_name').text}'.trim();
      _goTo(1);
      return;
    }
    if (_step == 1) {
      if (!_check(shopSchema, vendorShopValues(_form, legalDifferent: _legalDifferent))) return;
      if (_location == null) {
        setState(() {
          _errors = {'location': 'Tap “Use my current location” while you are at the shop.'};
          _shakeLocation++;
        });
        Haptics.warning();
        revealAboveSoon(_locationKey);
        return;
      }
      _goTo(2);
      return;
    }
    _submit();
  }

  void _goTo(int step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _errors = {};
      _step = step;
    });
  }

  /// The owner step again before sending: a Google sign-up that ended meanwhile ("Use a password instead", or its 30
  /// minutes ran out) leaves a form without a password.
  bool _ownerStillValid() {
    final errors = validate(_ownerSchema, _form);
    if (errors.isEmpty) return true;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = 0;
      _errors = {
        ...errors,
        if (_wasGoogle && _google == null) 'form': 'Your Google sign-up has ended. Choose a password, or sign up with Google again.',
      };
      _shake++;
    });
    Haptics.warning();
    return false;
  }

  Future<void> _submit() async {
    final location = _location;
    if (!_check(bankSchema, _form) || location == null || !_ownerStillValid()) return;
    final payload = vendorSignupPayload(_form, legalDifferent: _legalDifferent, payoutCycle: _payoutCycle, latitude: location.latitude, longitude: location.longitude);
    final google = _google;
    setState(() => _busy = true);
    try {
      // The email is proven first (a code sent to it): no account is created without that.
      final email = payload['email']! as String;
      final token = await verifySignupEmail(context, ref, email);
      if (token == null || !mounted) return;
      if (google != null) {
        await _registerWithGoogle(payload, google, emailToken: token);
        return;
      }
      await ref.read(authApiProvider).signupVendor({...payload, 'email_verification_token': token});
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
  Future<void> _registerWithGoogle(Map<String, Object> payload, PendingGoogleSignup google, {required String emailToken}) async {
    final email = payload['email']! as String;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final reduced = Motion.reduced(context);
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
      showSuccessFrame(overlay, reduced: reduced);
      // Signed in: the router sends the shop to its board.
    } on ApiError catch (error) {
      // The sign-up token is used, unknown or too old: back to the first step without Google.
      if (error.reason == 'GOOGLE_SIGNUP_EXPIRED' && mounted) {
        ref.read(googleSignupProvider.notifier).cancel();
        setState(() => _step = 0);
      }
      rethrow;
    }
  }

  /// Back goes one step back, not out of the screen with everything typed so far.
  void _back() {
    if (_step == 0) {
      context.canPop() ? context.pop() : context.go('/signup');
    } else {
      _goTo(_step - 1);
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
        _pair(
          _field('first_name', 'First name', autofillHints: const [AutofillHints.givenName]),
          _field('last_name', 'Last name', autofillHints: const [AutofillHints.familyName]),
        ),
        _field('email', 'Email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.email]),
        _field('phone', 'Phone', keyboardType: TextInputType.phone, autofillHints: const [AutofillHints.telephoneNumber]),
        _field('username', 'Username', capitalization: TextCapitalization.none, autofillHints: const [AutofillHints.username]),
        if (_google == null) _field('password', 'Password', password: true, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.'),
      ];

  List<Widget> _shop(Palette p) {
    final location = _location;
    final saved = location != null;
    final toggleLabel = _legalDifferent ? 'Use the same details for legal contact' : 'Different legal contact details?';
    return [
      _field('business_legal_name', 'Shop name', glyph: building2Glyph, capitalization: TextCapitalization.words, hint: "As registered (it's shown to customers)."),
      _field('phone_contact', 'Shop phone', keyboardType: TextInputType.phone),
      _field('email_contact', 'Shop email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: MergeSemantics(
            child: Semantics(
              checked: _legalDifferent,
              child: Pressable(
                button: false,
                semanticLabel: toggleLabel,
                excludeChildSemantics: true,
                onPressed: () => setState(() => _legalDifferent = !_legalDifferent),
                builder: (context, pressed) => Opacity(
                  opacity: pressed ? 0.5 : 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
                    child: Align(widthFactor: 1, alignment: Alignment.centerLeft, child: PbText(toggleLabel, variant: TextVariant.subheadStrong, tone: TextTone.link)),
                  ),
                ),
              ),
            ),
          ),
        ),
        // The legal contact opens and closes smoothly under its link.
        AnimatedSize(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          curve: Motion.ease,
          alignment: Alignment.topCenter,
          child: _legalDifferent
              ? FadeSlideIn(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _field('email_legal', 'Legal email', keyboardType: TextInputType.emailAddress, capitalization: TextCapitalization.none),
                      const SizedBox(height: 16),
                      _field('phone_legal', 'Legal phone', keyboardType: TextInputType.phone),
                    ]),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ]),
      KeyedSubtree(
        key: _locationKey,
        child: Shake(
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
      ),
      _field('address_line_1', 'Shop address', autofillHints: const [AutofillHints.streetAddressLine1]),
      _field('address_line_2', 'Landmark / area (optional)', autofillHints: const [AutofillHints.streetAddressLine2]),
      _pair(
        _field('city', 'City', autofillHints: const [AutofillHints.addressCity]),
        _field('pincode', 'Pincode', keyboardType: TextInputType.number, autofillHints: const [AutofillHints.postalCode], maxLength: 6),
      ),
      _field('state', 'State', autofillHints: const [AutofillHints.addressState]),
    ];
  }

  List<Widget> _payouts(Palette p, FeeSchedule? fees) => [
        PayoutCycleOptions(
          inset: false,
          header: 'How often should we pay you?',
          value: _payoutCycle,
          onChanged: (cycle) => setState(() => _payoutCycle = cycle),
          footer: 'You can change this later in Account. A change applies to new orders.',
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: p.accentSubtle, borderRadius: BorderRadius.circular(context.radii.card)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            const PbText('How fees work', variant: TextVariant.headline),
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              child: PbText(
                'The prices you set include GST${fees != null ? ' (${formatPercent(fees.gstPercent)})' : ''}, and customers pay exactly that. From each order, payment processing${fees != null ? ' (${formatPercent(fees.gatewayFeeWithGstPercent)} with GST)' : ''} comes off first. PrintBot\'s commission is a share of what\'s left, set by your payout cycle, plus GST. The rest is yours.',
                key: ValueKey(fees != null),
                variant: TextVariant.subhead,
                tone: TextTone.textSecondary,
              ),
            ),
            PbButton(
              label: 'See the full breakdown',
              icon: LucideIcons.calculator,
              variant: ButtonVariant.secondary,
              semanticHint: 'Opens a price calculator',
              onPressed: () => showFeeCalculatorSheet(context, cycle: _payoutCycle),
            ),
          ], 10)),
        ),
        _field('bank_account_holder_name', 'Account holder name'),
        _field('bank_account_number', 'Account number', keyboardType: TextInputType.number),
        _pair(
          _field('bank_ifsc_code', 'IFSC', upperCase: true, maxLength: 11),
          _field('bank_swift_code', 'SWIFT (optional)', upperCase: true, maxLength: 11),
        ),
        _field('bank_branch_address', 'Branch address'),
        _pair(
          _field('gstin', 'GSTIN', upperCase: true, maxLength: 15),
          _field('pan_number', 'PAN', upperCase: true, maxLength: 10),
        ),
        const PbBanner(tone: BannerTone.info, text: 'Your bank and tax details are encrypted and only used for payouts and verification.'),
      ];

  @override
  Widget build(BuildContext context) {
    _google = freshGoogleSignup(ref);
    if (_google != null) _wasGoogle = true;
    final p = context.pb;
    // Loaded from the start (as the Expo screen does) so the payout step has its rates ready.
    final fees = ref.watch(feesProvider).value;
    final formError = _errors['form'];
    final body = switch (_step) {
      0 => _owner(),
      1 => _shop(p),
      _ => _payouts(p, fees),
    };
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: AuthScaffold(
        back: true,
        onBack: _back,
        title: _step == 0 ? 'Register your shop' : _stepTitles[_step],
        subtitle: switch (_step) {
          0 => 'Get orders from customers nearby. No extra hardware.',
          1 => 'Customers see this when they pick a shop.',
          _ => 'How often and where we pay you. Bank details are checked once by our team.',
        },
        step: 'Step ${_step + 1} of ${_stepTitles.length}',
        progress: (_step + 1, _stepTitles.length),
        footer: const [LegalNote()],
        children: [
          // A refusal (checks or the API) shakes the form, message included.
          Shake(
            trigger: _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (_google != null) GoogleSignupNotice(onCancel: () => ref.read(googleSignupProvider.notifier).cancel()),
              if (formError != null) KeyedSubtree(key: _bannerKey, child: PbBanner(tone: BannerTone.danger, text: formError)),
              StepSwitcher(
                step: _step,
                child: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(body, 16))),
              ),
            ], 16)),
          ),
          PbButton(label: _step == 2 ? 'Register shop' : 'Continue', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _next),
        ],
      ),
    );
  }
}
