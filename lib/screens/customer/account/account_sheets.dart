import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import '../../../core/push/push.dart' show pushControllerProvider;
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../../secure/legal/devices.dart' show forgetThisDevice, legalKeystoreProvider;
import 'account_data.dart';

/// The Account sheets (expoPrintbotApp components/account/AccountSheets.tsx): profile, password, two-step
/// verification, delete account, GST details and shop hours. Each opens over the Account screen with its form; a
/// refused save shows why above the form and shakes it.

/// A titled group of fields inside a sheet (17 pt title, like ListSection headers).
class _FieldGroup extends StatelessWidget {
  const _FieldGroup({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Semantics(header: true, child: PbText(title, variant: TextVariant.headline)),
        ...children,
      ], 12));
}

/// Icon tile and a line of text, at the top of a sheet.
class _HeadRow extends StatelessWidget {
  const _HeadRow({this.icon, this.glyph, required this.tone, required this.text, this.variant = TextVariant.callout});
  final IconData? icon;
  final IconGlyph? glyph;
  final TileTone tone;
  final String text;
  final TextVariant variant;

  @override
  Widget build(BuildContext context) => Row(children: [
        glyph != null ? IconTile.glyph(glyph!, tone: tone, size: 44, iconSize: 22) : IconTile(icon!, tone: tone, size: 44, iconSize: 22),
        const SizedBox(width: 14),
        Expanded(child: PbText(text, variant: variant, tone: TextTone.textSecondary)),
      ]);
}

Widget _pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

/// The sheet body: 16 pt gutters, the form shaken when it's refused.
Widget _body(SheetForm form, {double gap = 16, required List<Widget?> children}) => Padding(
      padding: gutter,
      child: Shake(
        trigger: form.shake == 0 ? null : form.shake,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, gap)),
      ),
    );

// ---------------------------------------------------------------------------------------------------------------
// Profile
// ---------------------------------------------------------------------------------------------------------------

class _ProfileForm extends SheetForm {
  _ProfileForm(Json profile)
      : firstName = TextEditingController(text: asString(profile['first_name']) ?? ''),
        lastName = TextEditingController(text: asString(profile['last_name']) ?? ''),
        phone = TextEditingController(text: asString(profile['phone']) ?? ''),
        address = TextEditingController(text: asString(profile['address']) ?? ''),
        city = TextEditingController(text: asString(profile['city']) ?? ''),
        state = TextEditingController(text: asString(profile['state']) ?? ''),
        pincode = TextEditingController(text: asString(profile['pincode']) ?? ''),
        email = TextEditingController(text: asString(profile['email']) ?? '');

  final TextEditingController firstName, lastName, phone, address, city, state, pincode, email;

  Map<String, String> get fields => {
        'first_name': firstName.text.trim(),
        'last_name': lastName.text.trim(),
        'phone': phone.text.trim(),
        'address': address.text.trim(),
        'city': city.text.trim(),
        'state': state.text.trim(),
        'pincode': pincode.text.trim(),
      };

  @override
  void dispose() {
    for (final c in [firstName, lastName, phone, address, city, state, pincode, email]) {
      c.dispose();
    }
    super.dispose();
  }
}

/// Profile: name, phone, address.
Future<void> showProfileSheet(BuildContext context, WidgetRef ref, Json profile) {
  final form = _ProfileForm(profile);
  final email = asString(profile['email']);
  Future<void> save(BuildContext sheetContext) async {
    if (form.firstName.text.trim().isEmpty || form.lastName.text.trim().isEmpty) return form.fail('Please enter your first and last name.');
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      await updateMe(ref.read(apiClientProvider), form.fields);
      unawaited(reloadProfile(ref));
      Toasts.success('Profile updated');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } on ApiError catch (error) {
      form.fail(error.message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'Profile',
    listenable: form,
    builder: (context) => _body(form, gap: 24, children: [
      ListenableBuilder(
        listenable: Listenable.merge([form.firstName, form.lastName]),
        builder: (context, _) {
          final name = '${form.firstName.text} ${form.lastName.text}'.trim();
          return Row(children: [
            Avatar(name: name, size: 56, tone: AvatarTone.brand),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(name.isEmpty ? 'Your profile' : name, variant: TextVariant.title3, maxLines: 2),
                if (email != null) PbText(email, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 1),
              ]),
            ),
          ]);
        },
      ),
      if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
      _FieldGroup(title: 'Name', children: [
        _pair(
          PbTextField(label: 'First name', controller: form.firstName, autofillHints: const [AutofillHints.givenName], textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next),
          PbTextField(label: 'Last name', controller: form.lastName, autofillHints: const [AutofillHints.familyName], textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next),
        ),
      ]),
      _FieldGroup(title: 'Contact', children: [
        PbTextField(label: 'Phone', icon: LucideIcons.phone, controller: form.phone, keyboardType: TextInputType.phone, autofillHints: const [AutofillHints.telephoneNumber], textInputAction: TextInputAction.next),
        PbTextField(label: 'Email', icon: LucideIcons.mail, controller: form.email, enabled: false, hint: 'Contact support to change your email.'),
      ]),
      _FieldGroup(title: 'Address', children: [
        PbTextField(label: 'Address', controller: form.address, autofillHints: const [AutofillHints.fullStreetAddress], textInputAction: TextInputAction.next),
        _pair(
          PbTextField(label: 'City', controller: form.city, textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next),
          PbTextField(label: 'Pincode', controller: form.pincode, keyboardType: TextInputType.number, textInputAction: TextInputAction.next),
        ),
        PbTextField(label: 'State', controller: form.state, textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.done),
      ]),
    ]),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Save', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
}

// ---------------------------------------------------------------------------------------------------------------
// Password
// ---------------------------------------------------------------------------------------------------------------

class _PasswordForm extends SheetForm {
  final current = TextEditingController();
  final next = TextEditingController();
  final confirm = TextEditingController();

  @override
  void dispose() {
    current.dispose();
    next.dispose();
    confirm.dispose();
    super.dispose();
  }
}

/// Change password. The backend signs every session out after it, so this phone goes back to sign-in.
Future<void> showPasswordSheet(BuildContext context, WidgetRef ref) {
  final form = _PasswordForm();
  Future<void> save(BuildContext sheetContext) async {
    if (form.next.text.length < 8) return form.fail('Use at least 8 characters for the new password.');
    if (form.next.text != form.confirm.text) return form.fail("The new passwords don't match.");
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      await changePassword(ref.read(apiClientProvider), current: form.current.text, next: form.next.text, confirm: form.confirm.text);
      Toasts.success('Password changed', description: 'Please sign in again with your new password.');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
      await endLocalSession(ref);
    } on ApiError catch (error) {
      form.fail(error.message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'Change password',
    listenable: form,
    builder: (context) => AutofillGroup(
      child: _body(form, children: [
        const PbBanner(icon: LucideIcons.key_round, text: 'After the change, you sign in again with your new password.'),
        if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
        PbTextField(label: 'Current password', password: true, controller: form.current, autofillHints: const [AutofillHints.password], textInputAction: TextInputAction.next),
        PbTextField(label: 'New password', password: true, controller: form.next, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.', textInputAction: TextInputAction.next),
        PbTextField(label: 'Repeat new password', password: true, controller: form.confirm, autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.done),
      ]),
    ),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Change password', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
}

// ---------------------------------------------------------------------------------------------------------------
// Two-step verification
// ---------------------------------------------------------------------------------------------------------------

/// Two-step verification: email codes or an authenticator app; turning it off asks for the password. Turning it on
/// plays the success check before the sheet closes.
Future<void> showTwoFactorSheet(BuildContext context, {required bool enabled, required VoidCallback onChanged}) => showPbSheet<void>(
      context,
      title: 'Two-step verification',
      builder: (_) => _TwoFactorBody(enabled: enabled, onChanged: onChanged),
    );

class _TwoFactorBody extends ConsumerStatefulWidget {
  const _TwoFactorBody({required this.enabled, required this.onChanged});
  final bool enabled;
  final VoidCallback onChanged;

  @override
  ConsumerState<_TwoFactorBody> createState() => _TwoFactorBodyState();
}

class _TwoFactorBodyState extends ConsumerState<_TwoFactorBody> {
  final _code = TextEditingController();
  final _password = TextEditingController();
  String _method = 'email';
  Json? _setup;
  String? _error, _busy, _turnedOn;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    _password.addListener(_rebuild);
    _code.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(String key, Future<void> Function() action) async {
    setState(() {
      _busy = key;
      _error = null;
    });
    try {
      await action();
    } on ApiError catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _done(String title, {bool on = false}) async {
    widget.onChanged();
    if (on && mounted) {
      setState(() => _turnedOn = title);
      await Future<void>.delayed(Duration(milliseconds: Motion.reduced(context) ? 400 : 1000));
    }
    Toasts.success(title);
    if (mounted) Navigator.of(context).pop();
  }

  String get _secret => asString(_setup?['secret']) ?? asString(asJson(_setup?['data'])['secret']) ?? '';
  String? get _setupLink => asString(_setup?['otpauth_url']);

  Future<void> _openAuthenticator() async {
    final link = _setupLink;
    if (link == null) return;
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) setState(() => _error = 'No authenticator app found on this phone. Copy the key into yours instead.');
  }

  Widget _hint(IconData icon, String text) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 16, color: context.pb.textTertiary)),
        const SizedBox(width: 8),
        Expanded(child: PbText(text, variant: TextVariant.subhead, tone: TextTone.textSecondary)),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    if (_turnedOn != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Semantics(
          liveRegion: true,
          label: _turnedOn,
          excludeSemantics: true,
          child: Column(children: [
            SuccessCheck(size: 80, discColor: p.successSubtle, checkColor: p.success, haptic: false),
            FadeSlideIn(delay: const Duration(milliseconds: 250), child: PbText(_turnedOn!, variant: TextVariant.headline, align: TextAlign.center)),
          ]),
        ),
      );
    }
    final api = ref.read(apiClientProvider);
    final password = _password.text;
    final List<Widget?> content;
    if (widget.enabled) {
      content = [
        PbTextField(label: 'Your password', password: true, controller: _password, autofillHints: const [AutofillHints.password]),
        PbButton(
          label: 'Turn off two-step verification',
          variant: ButtonVariant.destructive,
          loading: _busy == 'disable',
          fullWidth: true,
          onPressed: () => _run('disable', () async {
            await disableTwoFactor(api, password);
            await _done('Two-step verification is off');
          }),
        ),
      ];
    } else {
      final Widget methodBody;
      if (_method == 'email') {
        methodBody = Column(key: const ValueKey('email'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _hint(LucideIcons.mail, "We'll email you a 6-digit code each time you sign in."),
          PbButton(
            label: 'Turn on email codes',
            loading: _busy == 'email',
            fullWidth: true,
            onPressed: password.isEmpty
                ? null
                : () => _run('email', () async {
                      await enableEmailTwoFactor(api, password);
                      await _done('Two-step verification is on', on: true);
                    }),
          ),
        ], 16));
      } else if (_setup != null) {
        methodBody = Column(key: const ValueKey('setup'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _hint(LucideIcons.smartphone, 'Add this key to your authenticator app, then enter the 6-digit code it shows.'),
          if (_setupLink != null) PbButton(label: 'Open authenticator app', icon: LucideIcons.smartphone, variant: ButtonVariant.secondary, fullWidth: true, onPressed: _openAuthenticator),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const PbText('Setup key', variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
            const SizedBox(height: 6),
            SelectionArea(child: PbText(_secret, variant: TextVariant.monoStrong)),
          ]),
          // The share sheet has Copy, as in the Expo app.
          Align(
            alignment: Alignment.centerLeft,
            child: PbButton(label: 'Copy or share the key', icon: LucideIcons.copy, variant: ButtonVariant.plain, onPressed: () => SharePlus.instance.share(ShareParams(text: _secret)).ignore()),
          ),
          PbTextField(
            label: '6-digit code',
            mono: true,
            controller: _code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          ),
          PbButton(
            label: 'Confirm',
            loading: _busy == 'app',
            fullWidth: true,
            onPressed: _code.text.length != 6 || password.isEmpty
                ? null
                : () => _run('app', () async {
                      await enableAuthenticatorTwoFactor(api, code: _code.text, password: password);
                      await _done('Two-step verification is on', on: true);
                    }),
          ),
        ], 16));
      } else {
        methodBody = Column(key: const ValueKey('app'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _hint(LucideIcons.smartphone, 'Use Google Authenticator, 1Password or a similar app.'),
          PbButton(
            label: 'Set up authenticator app',
            loading: _busy == 'setup',
            fullWidth: true,
            onPressed: () => _run('setup', () async {
              final result = await setupAuthenticatorTwoFactor(api);
              if (mounted) setState(() => _setup = result);
            }),
          ),
        ], 16));
      }
      content = [
        SegmentedControl<String>(
          segments: const [Segment('email', 'Email code'), Segment('app', 'Authenticator app')],
          value: _method,
          onChanged: (value) => setState(() => _method = value),
        ),
        PbTextField(label: 'Your password', password: true, controller: _password, autofillHints: const [AutofillHints.password]),
        SmoothSwitcher(child: methodBody),
      ];
    }
    return Padding(
      padding: gutter,
      child: Shake(
        trigger: _shake == 0 ? null : _shake,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _HeadRow(
            icon: LucideIcons.shield_check,
            tone: widget.enabled ? TileTone.success : TileTone.brand,
            text: widget.enabled
                ? 'On. You enter a code from your email or authenticator app when you sign in.'
                : 'Add a code to your sign-in, from your email or an authenticator app.',
          ),
          if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
          ...content,
        ], 16)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Delete account
// ---------------------------------------------------------------------------------------------------------------

class _PasswordOnlyForm extends SheetForm {
  final password = TextEditingController();

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }
}

/// Delete account (store requirement): asks for the password once.
Future<void> showDeleteAccountSheet(BuildContext context, WidgetRef ref) {
  final form = _PasswordOnlyForm();
  Future<void> remove() async {
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      await deleteMe(ref.read(apiClientProvider), form.password.text);
      // The deleted account's secure-document keys leave this phone too, before the session is cleared (as Expo does).
      await forgetThisDevice(ref.read(legalKeystoreProvider), ref.read(sessionProvider)).catchError((_) {});
      await ref.read(pushControllerProvider).unregisterPushNotifications();
      Toasts.success('Your account was deleted');
      await endLocalSession(ref);
    } on ApiError catch (error) {
      form.fail(error.message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'Delete your account?',
    listenable: form,
    builder: (context) => _body(form, children: [
      const _HeadRow(
        icon: LucideIcons.trash,
        tone: TileTone.danger,
        variant: TextVariant.body,
        text: 'This removes your profile and order history from PrintBot. Orders in progress are still completed or refunded.',
      ),
      const PbBanner(tone: BannerTone.warning, text: "This can't be undone."),
      if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
      PbTextField(label: 'Enter your password to confirm', password: true, controller: form.password, autofillHints: const [AutofillHints.password], onChanged: (_) => form.update(() {})),
    ]),
    footer: (context) => PbButton(
      size: ButtonSize.lg,
      variant: ButtonVariant.destructive,
      label: 'Delete my account',
      loading: form.saving,
      fullWidth: true,
      onPressed: form.password.text.isEmpty ? null : remove,
    ),
  ).whenComplete(form.disposeLater);
}

// ---------------------------------------------------------------------------------------------------------------
// GST details
// ---------------------------------------------------------------------------------------------------------------

class _GstForm extends SheetForm {
  _GstForm(Json profile)
      : gstin = TextEditingController(text: asString(profile['gstin']) ?? ''),
        legalName = TextEditingController(text: asString(profile['gst_legal_name']) ?? '');
  final TextEditingController gstin, legalName;
  String? gstinError, legalNameError;
  bool removing = false;

  @override
  void dispose() {
    gstin.dispose();
    legalName.dispose();
    super.dispose();
  }
}

/// GSTIN input: capitals and digits only, at most 15.
class _GstinFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = newValue.text.toUpperCase().replaceAll(RegExp('[^0-9A-Z]'), '');
    final clipped = text.length > 15 ? text.substring(0, 15) : text;
    return TextEditingValue(text: clipped, selection: TextSelection.collapsed(offset: clipped.length));
  }
}

/// Customers: GSTIN and legal name for tax invoices in the business's name. Server errors show on their field.
Future<void> showGstDetailsSheet(BuildContext context, WidgetRef ref, Json profile) {
  final form = _GstForm(profile);
  final saved = asString(profile['gstin']) != null;
  void fail(ApiError error) {
    form.update(() {
      if (error.reason == 'INVALID_GSTIN') {
        form.gstinError = error.message;
      } else if (error.reason == 'LEGAL_NAME_REQUIRED') {
        form.legalNameError = error.message;
      } else {
        form.error = error.message;
      }
      form.shake++;
    });
  }

  Future<void> submit(BuildContext sheetContext) async {
    if (form.gstin.text.length != 15) {
      form.update(() {
        form.gstinError = 'A GSTIN has 15 characters.';
        form.error = null;
        form.legalNameError = null;
        form.shake++;
      });
      return;
    }
    form.update(() {
      form.gstinError = form.legalNameError = form.error = null;
      form.saving = true;
    });
    try {
      await updateMyGst(ref.read(apiClientProvider), gstin: form.gstin.text, legalName: form.legalName.text.trim());
      unawaited(reloadProfile(ref));
      Toasts.success('GST details saved');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } on ApiError catch (error) {
      fail(error);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  Future<void> remove(BuildContext sheetContext) async {
    final ok = await confirmAction(
      sheetContext,
      title: 'Remove your GST details?',
      message: "Invoices of orders you collect from now on won't show a GSTIN.",
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok) return;
    form.update(() => form.removing = true);
    try {
      await updateMyGst(ref.read(apiClientProvider));
      unawaited(reloadProfile(ref));
      Toasts.success('GST details removed');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } on ApiError catch (error) {
      fail(error);
    } finally {
      form.update(() => form.removing = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'GST details',
    listenable: form,
    builder: (context) => _body(form, children: [
      const _HeadRow(glyph: building2Glyph, tone: TileTone.brand, text: "For tax invoices in your business's name. Used on invoices of orders you collect from now on."),
      if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
      PbTextField(
        label: 'GSTIN',
        mono: true,
        controller: form.gstin,
        placeholder: '27AAPFU0939F1ZV',
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [_GstinFormatter()],
        error: form.gstinError,
        hint: '15 characters, as on your GST registration.',
        onChanged: (_) => form.gstinError == null ? null : form.update(() => form.gstinError = null),
      ),
      PbTextField(
        label: 'Legal name',
        controller: form.legalName,
        placeholder: 'As registered with this GSTIN',
        autofillHints: const [AutofillHints.organizationName],
        textCapitalization: TextCapitalization.words,
        error: form.legalNameError,
        onChanged: (_) => form.legalNameError == null ? null : form.update(() => form.legalNameError = null),
      ),
    ]),
    footer: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      PbButton(size: ButtonSize.lg, label: 'Save', onPressed: () => submit(context), loading: form.saving, fullWidth: true),
      if (saved) PbButton(size: ButtonSize.lg, label: 'Remove GST details', variant: ButtonVariant.destructiveSecondary, onPressed: () => remove(context), loading: form.removing, fullWidth: true),
    ], 12)),
  ).whenComplete(form.disposeLater);
}

// ---------------------------------------------------------------------------------------------------------------
// Shop hours
// ---------------------------------------------------------------------------------------------------------------

class _HoursForm extends SheetForm {
  _HoursForm(Json vendor)
      : opening = TextEditingController(text: _five(asString(vendor['opening_time']))),
        closing = TextEditingController(text: _five(asString(vendor['closing_time'])));
  final TextEditingController opening, closing;

  static String _five(String? value) => value == null ? '' : (value.length < 5 ? value : value.substring(0, 5));

  @override
  void dispose() {
    opening.dispose();
    closing.dispose();
    super.dispose();
  }
}

/// "09:00" or "21:30" (24-hour), or empty for "not set".
bool validShopTime(String value) => value.isEmpty || RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value);

/// Shop owners: business details (read-only) and opening hours.
Future<void> showShopDetailsSheet(BuildContext context, WidgetRef ref, Json vendor) {
  final form = _HoursForm(vendor);
  Future<void> save(BuildContext sheetContext) async {
    final opening = form.opening.text.trim(), closing = form.closing.text.trim();
    if (!validShopTime(opening) || !validShopTime(closing)) return form.fail('Use 24-hour time like 09:00 or 21:30.');
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      await updateMyVendorBusiness(ref.read(apiClientProvider), {'opening_time': opening.isEmpty ? null : opening, 'closing_time': closing.isEmpty ? null : closing});
      ref.invalidate(meProvider);
      Toasts.success('Opening hours saved');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } on ApiError catch (error) {
      form.fail(error.message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  final gstin = asString(vendor['gstin']);
  return showPbSheet<void>(
    context,
    title: 'Shop hours',
    listenable: form,
    builder: (context) => Shake(
      trigger: form.shake == 0 ? null : form.shake,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (form.error != null) Padding(padding: gutter, child: PbBanner(tone: BannerTone.danger, text: form.error!)),
        ListSection(header: 'Business details', footer: 'Contact support to change business details.', children: [
          ListRow(icon: LucideIcons.store, title: 'Shop name', subtitle: asString(vendor['business_legal_name']) ?? 'Not set'),
          ListRow(icon: LucideIcons.file_text, title: 'GSTIN', value: gstin ?? 'Not added', monoValue: gstin != null),
        ]),
        Padding(
          padding: gutter,
          child: _FieldGroup(title: 'Opening hours', children: [
            _pair(
              PbTextField(label: 'Opens at', icon: LucideIcons.clock, controller: form.opening, placeholder: '09:00', keyboardType: TextInputType.datetime),
              PbTextField(label: 'Closes at', icon: LucideIcons.clock, controller: form.closing, placeholder: '21:00', keyboardType: TextInputType.datetime),
            ),
            const PbText('Customers can’t order outside these hours. Use “Open for orders” for breaks.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ]),
        ),
      ], 24)),
    ),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Save hours', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
}
