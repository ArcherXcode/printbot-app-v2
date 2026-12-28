import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../ui/private_screen.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import '../../../core/push/push.dart' show pushControllerProvider;
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../../../features/auth/methods_api.dart';
import '../../../features/auth/security_unlock.dart';
import '../../secure/legal/devices.dart' show forgetThisDevice, legalKeystoreProvider;
import '../../secure/legal/known_devices.dart' show knownDeviceStoreProvider;
import 'account_data.dart';
import 'sign_in_security.dart' show RecoveryCodeList;

/// The Account sheets (expoPrintbotApp components/account/AccountSheets.tsx): profile, password, two-step
/// verification, delete account and shop hours. Each opens over the Account screen with its form; a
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
  const _HeadRow({required this.icon, required this.tone, required this.text, this.variant = TextVariant.callout});
  final IconData icon;
  final TileTone tone;
  final String text;
  final TextVariant variant;

  @override
  Widget build(BuildContext context) => Row(children: [
        IconTile(icon, tone: tone, size: 44, iconSize: 22),
        const SizedBox(width: 14),
        Expanded(child: PbText(text, variant: variant, tone: TextTone.textSecondary)),
      ]);
}

Widget _pair(Widget a, Widget b) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

/// The sheet body: 16 pt gutters, the form shaken when it's refused.
Widget _body(SheetForm form, {double gap = 16, required List<Widget?> children}) => Builder(
      builder: (context) => Padding(
        padding: context.gutter,
        child: Shake(
          trigger: form.shake == 0 ? null : form.shake,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, gap)),
        ),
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

/// Profile: name, phone, address, and at the bottom the way to delete the account (`closeAccountLabel`, e.g. "Delete
/// account"): tapping it closes this sheet, then `onCloseAccount` asks for confirmation. Without one, no button.
Future<void> showProfileSheet(BuildContext context, WidgetRef ref, Json profile, {String? closeAccountLabel, VoidCallback? onCloseAccount}) async {
  const closeAccount = 'close-account';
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

  final choice = await showPbSheet<String>(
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
      if (closeAccountLabel != null && onCloseAccount != null)
        _FieldGroup(title: 'Account', children: [
          PbButton(
            label: closeAccountLabel,
            icon: LucideIcons.trash,
            variant: ButtonVariant.destructiveSecondary,
            fullWidth: true,
            onPressed: form.saving ? null : () => Navigator.of(context).pop(closeAccount),
          ),
        ]),
    ]),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Save', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
  if (choice == closeAccount) onCloseAccount?.call();
}

// ---------------------------------------------------------------------------------------------------------------
// Password
// ---------------------------------------------------------------------------------------------------------------

class _PasswordForm extends SheetForm {
  final next = TextEditingController();
  final confirm = TextEditingController();

  @override
  void dispose() {
    next.dispose();
    confirm.dispose();
    super.dispose();
  }
}

/// Change password. The backend signs every session out after it, so this phone goes back to sign-in.
Future<void> showPasswordSheet(BuildContext context, WidgetRef ref) async {
  if (!await ensureSecurityUnlocked(context, ref) || !context.mounted) return;
  final form = _PasswordForm();
  Future<void> save(BuildContext sheetContext) async {
    if (form.next.text.length < 8) return form.fail('Use at least 8 characters for the new password.');
    if (form.next.text != form.confirm.text) return form.fail("The new passwords don't match.");
    form.update(() {
      form.saving = true;
      form.error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final changed = await withPassword(sheetContext, ref, (current) async {
        await changePassword(api, current: current, next: form.next.text, confirm: form.confirm.text);
        return true;
      });
      if (changed == null) return;
      Toasts.success('Password changed', description: 'Please sign in again with your new password.');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
      await endLocalSession(ref);
    } on ApiError catch (error) {
      form.fail(error.message);
    } finally {
      form.update(() => form.saving = false);
    }
  }

  await showPbSheet<void>(
    context,
    title: 'Change password',
    listenable: form,
    builder: (context) => AutofillGroup(
      child: _body(form, children: [
        const PbBanner(icon: LucideIcons.key_round, text: 'After the change, you sign in again with your new password.'),
        if (form.error != null) PbBanner(tone: BannerTone.danger, text: form.error!),
        PbTextField(label: 'New password', password: true, autofocus: true, controller: form.next, autofillHints: const [AutofillHints.newPassword], hint: 'At least 8 characters.', textInputAction: TextInputAction.next),
        PbTextField(label: 'Repeat new password', password: true, controller: form.confirm, autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.done),
      ]),
    ),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Change password', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
}

// ---------------------------------------------------------------------------------------------------------------
// Two-step verification
// ---------------------------------------------------------------------------------------------------------------

/// Two-step verification: email codes or an authenticator app; with the settings unlocked. Turning it on
/// plays the success check before the sheet closes; turning on the authenticator app also makes the account's recovery
/// codes with the same password and shows them this once (docs/sign-in-methods.md), before the sheet closes.
Future<void> showTwoFactorSheet(BuildContext context, WidgetRef ref, {required bool enabled, required VoidCallback onChanged}) async {
  if (!await ensureSecurityUnlocked(context, ref) || !context.mounted) return;
  await showPbSheet<void>(
    context,
    title: 'Two-step verification',
    builder: (_) => _TwoFactorBody(enabled: enabled, onChanged: onChanged),
  );
}

class _TwoFactorBody extends ConsumerStatefulWidget {
  const _TwoFactorBody({required this.enabled, required this.onChanged});
  final bool enabled;
  final VoidCallback onChanged;

  @override
  ConsumerState<_TwoFactorBody> createState() => _TwoFactorBodyState();
}

class _TwoFactorBodyState extends ConsumerState<_TwoFactorBody> {
  final _code = TextEditingController();
  String _method = 'email';
  Json? _setup;
  String? _error, _busy, _turnedOn;
  int _shake = 0;

  /// Made right after the authenticator was turned on: shown once before the sheet closes.
  List<String>? _recoveryCodes;

  @override
  void initState() {
    super.initState();
    _code.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    _code.dispose();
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

  /// Runs a change with the password that unlocked the settings; false when the person closed the password sheet.
  Future<bool> _confirmed(Future<void> Function(String password) change) async =>
      await withPassword(context, ref, (password) async {
        await change(password);
        return true;
      }) ??
      false;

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
    if (_recoveryCodes case final codes?) {
      return Padding(
        padding: context.gutter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          const _HeadRow(
            icon: LucideIcons.shield_check,
            tone: TileTone.success,
            text: 'Your authenticator app is on. If you ever lose your phone, a recovery code signs you in instead.',
          ),
          RecoveryCodeList(codes: codes),
          PbButton(label: "I've saved them", size: ButtonSize.lg, fullWidth: true, onPressed: () => Navigator.of(context).pop()),
        ], 16)),
      );
    }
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
    final List<Widget?> content;
    if (widget.enabled) {
      content = [
        PbButton(
          label: 'Turn off two-step verification',
          variant: ButtonVariant.destructive,
          loading: _busy == 'disable',
          fullWidth: true,
          onPressed: () => _run('disable', () async {
            if (!await _confirmed((password) => disableTwoFactor(api, password))) return;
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
            onPressed: () => _run('email', () async {
              if (!await _confirmed((password) => enableEmailTwoFactor(api, password))) return;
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
            PrivateScreen(child: SelectionArea(child: PbText(_secret, variant: TextVariant.monoStrong))),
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
            onPressed: _code.text.length != 6
                ? null
                : () => _run('app', () async {
                      // Opening the authenticator app left PrintBot, so this asks for the password again.
                      if (!await _confirmed((password) => enableAuthenticatorTwoFactor(api, code: _code.text, password: password))) return;
                      final password = ref.read(securityUnlockProvider).password ?? '';
                      // Recovery codes for a lost phone, made now with the same password. Without them (an older server)
                      // two-step still works; they can be made later from Recovery codes.
                      final made = await ref.read(methodsApiProvider).makeRecoveryCodes(password).then<NewRecoveryCodes?>((made) => made, onError: (_) => null);
                      if (made != null && made.codes.isNotEmpty) {
                        widget.onChanged();
                        Haptics.success();
                        Toasts.success('Authenticator app is on');
                        if (mounted) setState(() => _recoveryCodes = made.codes);
                        return;
                      }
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
        SmoothSwitcher(child: methodBody),
      ];
    }
    return Padding(
      padding: context.gutter,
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
      await forgetThisDevice(ref.read(legalKeystoreProvider), ref.read(sessionProvider), ref.read(knownDeviceStoreProvider)).catchError((_) {});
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
        if (form.error != null) Padding(padding: context.gutter, child: PbBanner(tone: BannerTone.danger, text: form.error!)),
        ListSection(header: 'Business details', footer: 'Contact support to change business details.', children: [
          ListRow(icon: LucideIcons.store, title: 'Shop name', subtitle: asString(vendor['business_legal_name']) ?? 'Not set'),
          ListRow(icon: LucideIcons.file_text, title: 'GSTIN', value: gstin ?? 'Not added', monoValue: gstin != null),
        ]),
        Padding(
          padding: context.gutter,
          child: _FieldGroup(title: 'Opening hours', children: [
            _pair(
              PbTextField(label: 'Opens at', icon: LucideIcons.clock, controller: form.opening, placeholder: '09:00', keyboardType: TextInputType.datetime),
              PbTextField(label: 'Closes at', icon: LucideIcons.clock, controller: form.closing, placeholder: '21:00', keyboardType: TextInputType.datetime),
            ),
            const PbText('Outside these hours customers see that you’re closed. They can still order, and you accept or reject those orders in your first hour. Use “Shop open” for breaks.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ]),
        ),
      ], 24)),
    ),
    footer: (context) => PbButton(size: ButtonSize.lg, label: 'Save hours', onPressed: () => save(context), loading: form.saving, fullWidth: true),
  ).whenComplete(form.disposeLater);
}
