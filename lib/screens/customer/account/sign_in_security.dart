import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/auth/google_sign_in.dart';
import '../../../features/auth/google_widgets.dart';
import '../../../features/auth/methods_api.dart';
import '../../../features/auth/platform_credentials.dart';
import '../../../features/device/device_model.dart';
import '../../../ui/ui.dart';

/// Account → Sign-in and security: the sheets for passkeys, recovery codes and the Google account
/// (reactPrintbotDashboard src/modules/users/components/PasskeysSheet.tsx, RecoveryCodes.tsx, GoogleAccountSheet.tsx;
/// API in docs/sign-in-methods.md). Adding or removing a way to sign in asks for the password (or, for passkeys, one of
/// the account's passkeys); each change reloads the account's methods so the rows behind the sheet follow.

/// Where someone who signed up with Google (and never chose a password) gets one: the app's reset flow is on the
/// sign-in screen.
const _setPasswordHint = 'Signed up with Google and never set one? Sign out, then use “Forgot password?” to choose one.';

/// The status block at the top of a sheet: a tile, the status in its tone ("3 of 10 left" in amber) and a line.
class _StatusHead extends StatelessWidget {
  const _StatusHead({required this.leading, required this.status, required this.tone, required this.text});
  final Widget leading;
  final String status, text;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: context.pb.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.card)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          leading,
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(
                status,
                variant: TextVariant.headline,
                tone: switch (tone) {
                  StatusTone.success => TextTone.successText,
                  StatusTone.warning => TextTone.warningText,
                  _ => TextTone.text,
                },
              ),
              const SizedBox(height: 4),
              PbText(text, variant: TextVariant.subhead, tone: TextTone.textSecondary),
            ]),
          ),
        ]),
      );
}

Widget _heading(String title) => Semantics(header: true, child: PbText(title, variant: TextVariant.headline));

/// "Added 24 Oct 2026 · last used 5 min ago".
String passkeySummary(Passkey passkey, {DateTime? now}) {
  final added = formatDate(passkey.createdAt);
  final used = passkey.lastUsedAt != null ? 'last used ${relativeTime(passkey.lastUsedAt, now: now).toLowerCase()}' : 'not used yet';
  return [if (passkey.synced) 'Synced', if (added != null) 'Added $added', used].join(' · ');
}

/// A passkey proof: one of the account's passkeys signs a fresh challenge (instead of typing the password).
Future<PasskeyProof> confirmWithPasskey(WidgetRef ref) async {
  final api = ref.read(methodsApiProvider);
  final ceremony = await api.reauthOptions();
  final credential = await ref.read(platformCredentialsProvider).getPasskey(ceremony.publicKey);
  return api.reauth(ceremony.ceremonyId, credential);
}

// ---------------------------------------------------------------------------------------------------------------
// Passkeys
// ---------------------------------------------------------------------------------------------------------------

/// Passkeys: the account's list (tap one to rename or remove it) and adding one on this phone.
Future<void> showPasskeysSheet(BuildContext context) => showPbSheet<void>(context, title: 'Passkeys', cancelLabel: 'Close', builder: (_) => const _PasskeysBody());

class _PasskeysBody extends ConsumerStatefulWidget {
  const _PasskeysBody();

  @override
  ConsumerState<_PasskeysBody> createState() => _PasskeysBodyState();
}

enum _Via { password, passkey }

class _PasskeysBodyState extends ConsumerState<_PasskeysBody> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  String? _error, _passwordError;
  _Via? _adding;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    deviceModelName().then((name) {
      if (mounted && _name.text.isEmpty) _name.text = name;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _fail({String? error, String? passwordError}) {
    Haptics.error();
    setState(() {
      _error = error;
      _passwordError = passwordError;
      _shake++;
    });
  }

  Future<void> _add(_Via via) async {
    if (_adding != null) return;
    final name = _name.text.trim();
    if (name.isEmpty) return _fail(error: 'Give the passkey a name, so you can tell it apart later.');
    if (via == _Via.password && _password.text.isEmpty) return _fail(passwordError: 'Enter your password.');
    setState(() {
      _adding = via;
      _error = null;
      _passwordError = null;
    });
    final api = ref.read(methodsApiProvider);
    try {
      final HolderProof proof = via == _Via.password ? PasswordProof(_password.text) : await confirmWithPasskey(ref);
      final ceremony = await api.registrationOptions(proof);
      final credential = await ref.read(platformCredentialsProvider).createPasskey(ceremony.publicKey);
      await api.register(ceremony.ceremonyId, name, credential);
      Haptics.success();
      Toasts.success('Passkey added', description: 'You can now sign in with it, no password needed.');
      _password.clear();
      ref.invalidate(signInMethodsProvider);
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      if (mounted) _fail(error: error.message);
    } on ApiError catch (error) {
      if (!mounted) return;
      if (via == _Via.password && error.status == 401 && error.reason == null) {
        _fail(passwordError: passwordErrorMessage(error));
      } else {
        _fail(error: error.message);
      }
    } finally {
      if (mounted) setState(() => _adding = null);
    }
  }

  Future<void> _manage(Passkey passkey, {required bool canUsePasskey}) => showActionSheet(context, title: passkey.name, options: [
        SheetOption('Rename', () => showRenamePasskeySheet(context, passkey)),
        SheetOption('Remove', () => showRemovePasskeySheet(context, passkey, canUsePasskey: canUsePasskey), destructive: true),
      ]);

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(signInMethodsProvider);
    final passkeys = query.value?.passkeys ?? const <Passkey>[];
    final supported = ref.watch(platformCredentialsProvider).passkeysSupported;
    final busy = _adding != null;
    final loading = query.isLoading && query.value == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      if (loading) Padding(padding: context.gutter, child: const SkeletonRows(count: 2, withLeading: true, inset: false)),
      if (!loading && passkeys.isEmpty)
        Padding(
          padding: context.gutter,
          child: _StatusHead(
            leading: IconTile(LucideIcons.fingerprint_pattern, tone: TileTone.brand, size: 40, iconSize: 20, background: context.pb.surface),
            status: 'No passkeys yet',
            tone: StatusTone.neutral,
            text: "Sign in with your fingerprint, face or screen lock instead of a password. A passkey stays on your phone (or in your password manager) and can't be phished or guessed.",
          ),
        ),
      if (passkeys.isNotEmpty)
        ListSection(header: 'Your passkeys', children: [
          for (final passkey in passkeys)
            ListRow(
              icon: passkey.synced ? LucideIcons.cloud : LucideIcons.key_round,
              iconTone: TileTone.success,
              title: passkey.name,
              subtitle: passkeySummary(passkey),
              semanticHint: 'Rename or remove',
              onPressed: () => _manage(passkey, canUsePasskey: supported),
            ),
        ]),
      Padding(
        padding: context.gutter,
        child: Shake(
          trigger: _shake == 0 ? null : _shake,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            _heading('Add a passkey'),
            if (!supported)
              const PbBanner(tone: BannerTone.warning, text: "This phone can't make passkeys. Add one from PrintBot on the web or another phone.")
            else ...[
              PbTextField(label: 'Name', controller: _name, maxLength: 60, textCapitalization: TextCapitalization.sentences, hint: 'So you know which device it is.'),
              PbTextField(
                label: 'Your password',
                controller: _password,
                password: true,
                autofillHints: const [AutofillHints.password],
                error: _passwordError,
                hint: _passwordError == null ? "We check it's you before adding a way to sign in. $_setPasswordHint" : null,
                onChanged: (_) => _passwordError == null ? null : setState(() => _passwordError = null),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _add(_Via.password),
              ),
              if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
              PbButton(label: 'Add passkey', icon: LucideIcons.plus, size: ButtonSize.lg, fullWidth: true, loading: _adding == _Via.password, onPressed: busy ? null : () => _add(_Via.password)),
              if (passkeys.isNotEmpty)
                PbButton(
                  label: 'Use a passkey instead of your password',
                  icon: LucideIcons.key_round,
                  variant: ButtonVariant.secondary,
                  fullWidth: true,
                  loading: _adding == _Via.passkey,
                  onPressed: busy ? null : () => _add(_Via.passkey),
                ),
            ],
          ], 16)),
        ),
      ),
    ], 24));
  }
}

/// Rename a passkey.
Future<void> showRenamePasskeySheet(BuildContext context, Passkey passkey) =>
    showPbSheet<void>(context, title: 'Rename passkey', builder: (_) => _RenameBody(passkey: passkey));

class _RenameBody extends ConsumerStatefulWidget {
  const _RenameBody({required this.passkey});
  final Passkey passkey;

  @override
  ConsumerState<_RenameBody> createState() => _RenameBodyState();
}

class _RenameBodyState extends ConsumerState<_RenameBody> {
  late final _name = TextEditingController(text: widget.passkey.name);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _error = 'Enter a name.');
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(methodsApiProvider).rename(widget.passkey.id, name);
      ref.invalidate(signInMethodsProvider);
      Toasts.success('Passkey renamed');
      if (mounted) Navigator.of(context).pop();
    } on ApiError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          PbTextField(label: 'Name', controller: _name, maxLength: 60, autofocus: true, error: _error, textInputAction: TextInputAction.done, onSubmitted: (_) => _save()),
          PbButton(label: 'Save', size: ButtonSize.lg, fullWidth: true, loading: _saving, onPressed: _save),
        ], 16)),
      );
}

/// Remove a passkey: the password, or one of the account's passkeys.
Future<void> showRemovePasskeySheet(BuildContext context, Passkey passkey, {required bool canUsePasskey}) =>
    showPbSheet<void>(context, title: 'Remove “${passkey.name}”?', builder: (_) => _RemoveBody(passkey: passkey, canUsePasskey: canUsePasskey));

class _RemoveBody extends ConsumerStatefulWidget {
  const _RemoveBody({required this.passkey, required this.canUsePasskey});
  final Passkey passkey;
  final bool canUsePasskey;

  @override
  ConsumerState<_RemoveBody> createState() => _RemoveBodyState();
}

class _RemoveBodyState extends ConsumerState<_RemoveBody> {
  final _password = TextEditingController();
  String? _error;
  _Via? _pending;
  int _shake = 0;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _remove(_Via via) async {
    if (_pending != null) return;
    if (via == _Via.password && _password.text.isEmpty) {
      setState(() {
        _error = 'Enter your password.';
        _shake++;
      });
      return;
    }
    setState(() {
      _pending = via;
      _error = null;
    });
    try {
      final HolderProof proof = via == _Via.password ? PasswordProof(_password.text) : await confirmWithPasskey(ref);
      await ref.read(methodsApiProvider).remove(widget.passkey.id, proof);
      ref.invalidate(signInMethodsProvider);
      Haptics.success();
      Toasts.success('Passkey removed', description: '“${widget.passkey.name}” can no longer sign you in.');
      if (mounted) Navigator.of(context).pop();
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ApiError catch (error) {
      if (mounted) {
        Haptics.error();
        setState(() {
          _error = via == _Via.password ? passwordErrorMessage(error) : error.message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: Shake(
          trigger: _shake == 0 ? null : _shake,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            const PbText('It will no longer sign you in. You can add it again later.', variant: TextVariant.callout, tone: TextTone.textSecondary),
            PbTextField(
              label: 'Your password',
              controller: _password,
              password: true,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _remove(_Via.password),
            ),
            if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
            PbButton(
              label: 'Remove passkey',
              variant: ButtonVariant.destructive,
              size: ButtonSize.lg,
              fullWidth: true,
              loading: _pending == _Via.password,
              onPressed: _pending != null ? null : () => _remove(_Via.password),
            ),
            if (widget.canUsePasskey)
              PbButton(
                label: 'Confirm with a passkey instead',
                icon: LucideIcons.key_round,
                variant: ButtonVariant.secondary,
                fullWidth: true,
                loading: _pending == _Via.passkey,
                onPressed: _pending != null ? null : () => _remove(_Via.passkey),
              ),
          ], 16)),
        ),
      );
}

// ---------------------------------------------------------------------------------------------------------------
// Recovery codes
// ---------------------------------------------------------------------------------------------------------------

/// Freshly made recovery codes, shown this once: two columns of codes and "Copy codes" (no file, by design).
class RecoveryCodeList extends StatefulWidget {
  const RecoveryCodeList({super.key, required this.codes});
  final List<String> codes;

  @override
  State<RecoveryCodeList> createState() => _RecoveryCodeListState();
}

class _RecoveryCodeListState extends State<RecoveryCodeList> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.codes.join('\n')));
    Haptics.success();
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final codes = widget.codes;
    final half = (codes.length / 2).ceil();
    Widget column(Iterable<String> items) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final code in items) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: PbText(code, variant: TextVariant.monoStrong, tabular: true)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      const PbBanner(
        tone: BannerTone.warning,
        title: 'Save these codes now',
        text: "They're shown only once. Keep them somewhere safe, like your password manager. Each code signs you in once if you can't use your authenticator app.",
      ),
      Semantics(
        label: 'Recovery codes: ${codes.join(', ')}',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(color: context.pb.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.card)),
          child: SelectionArea(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              column(codes.take(half)),
              const SizedBox(width: 16),
              column(codes.skip(half)),
            ]),
          ),
        ),
      ),
      PbButton(
        label: _copied ? 'Copied' : 'Copy codes',
        icon: _copied ? LucideIcons.check : LucideIcons.copy,
        variant: ButtonVariant.secondary,
        fullWidth: true,
        onPressed: _copy,
      ),
    ], 16));
  }
}

/// Recovery codes of an account with an authenticator app: how many are left, and making a new set (the password).
Future<void> showRecoveryCodesSheet(BuildContext context) =>
    showPbSheet<void>(context, title: 'Recovery codes', cancelLabel: 'Close', builder: (_) => const _RecoveryBody());

class _RecoveryBody extends ConsumerStatefulWidget {
  const _RecoveryBody();

  @override
  ConsumerState<_RecoveryBody> createState() => _RecoveryBodyState();
}

class _RecoveryBodyState extends ConsumerState<_RecoveryBody> {
  final _password = TextEditingController();
  List<String>? _codes;
  String? _error;
  bool _making = false;
  int _shake = 0;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (_making) return;
    if (_password.text.isEmpty) {
      setState(() {
        _error = 'Enter your password.';
        _shake++;
      });
      return;
    }
    setState(() {
      _making = true;
      _error = null;
    });
    try {
      final made = await ref.read(methodsApiProvider).makeRecoveryCodes(_password.text);
      Haptics.success();
      _password.clear();
      ref.invalidate(signInMethodsProvider);
      if (mounted) setState(() => _codes = made.codes);
    } on ApiError catch (error) {
      if (mounted) {
        Haptics.error();
        setState(() {
          _error = passwordErrorMessage(error);
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _making = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(signInMethodsProvider).value?.recoveryCodes ?? const RecoveryCodesStatus();
    final codes = _codes;
    return Padding(
      padding: context.gutter,
      child: Shake(
        trigger: _shake == 0 ? null : _shake,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _StatusHead(
            leading: IconTile(LucideIcons.life_buoy, tone: status.low ? TileTone.warning : TileTone.success, size: 40, iconSize: 20, background: context.pb.surface),
            status: status.total == 0 ? 'None made yet' : '${status.remaining} of ${status.total} left',
            tone: status.low ? StatusTone.warning : StatusTone.success,
            text: status.total == 0
                ? "One-time codes for when you can't use your authenticator app. Make a set now, so a lost or broken phone can't lock you out."
                : 'Made on ${formatDate(status.createdAt) ?? 'an earlier day'}. Making new codes stops the old ones from working.',
          ),
          if (codes != null) ...[
            RecoveryCodeList(codes: codes),
            PbButton(label: "I've saved them", size: ButtonSize.lg, fullWidth: true, onPressed: () => Navigator.of(context).pop()),
          ] else ...[
            PbTextField(
              label: 'Your password',
              controller: _password,
              password: true,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _make(),
            ),
            if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
            PbButton(label: status.total == 0 ? 'Make recovery codes' : 'Make new codes', size: ButtonSize.lg, fullWidth: true, loading: _making, onPressed: _make),
          ],
        ], 16)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Google account
// ---------------------------------------------------------------------------------------------------------------

/// Linking a Google account to sign in with it, or unlinking it. Both need the password: an account is only ever linked
/// by its signed-in holder (never because an email matches), and it stops using Google only once its holder knows the
/// password.
Future<void> showGoogleAccountSheet(BuildContext context) =>
    showPbSheet<void>(context, title: 'Google account', cancelLabel: 'Close', builder: (_) => const _GoogleBody());

class _GoogleBody extends ConsumerStatefulWidget {
  const _GoogleBody();

  @override
  ConsumerState<_GoogleBody> createState() => _GoogleBodyState();
}

class _GoogleBodyState extends ConsumerState<_GoogleBody> {
  final _password = TextEditingController();
  String? _error;
  bool _pending = false;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() change) async {
    if (_pending) return;
    setState(() {
      _pending = true;
      _error = null;
    });
    try {
      await change();
      _password.clear();
      ref.invalidate(signInMethodsProvider);
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ApiError catch (error) {
      if (mounted) {
        Haptics.error();
        setState(() {
          _error = passwordErrorMessage(error);
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _link() => _run(() async {
        final config = await ref.read(signInMethodsConfigProvider.future);
        if (!mounted) return;
        final token = await requestGoogleIdToken(context, ref, config);
        if (token == null) return;
        await ref.read(methodsApiProvider).linkGoogle(token, _password.text);
        Haptics.success();
        Toasts.success('Google account linked', description: 'You can now sign in with Google.');
      });

  Future<void> _unlink() => _run(() async {
        await ref.read(methodsApiProvider).unlinkGoogle(_password.text);
        Haptics.success();
        Toasts.success('Google account unlinked', description: 'It can no longer sign you in.');
      });

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(signInMethodsProvider).value?.google ?? const GoogleLink();
    final missing = _password.text.isEmpty;
    final used = link.lastUsedAt != null ? ' · last used ${relativeTime(link.lastUsedAt).toLowerCase()}' : '';
    return Padding(
      padding: context.gutter,
      child: Shake(
        trigger: _shake == 0 ? null : _shake,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _StatusHead(
            leading: const GoogleTile(),
            status: link.linked ? 'Linked' : 'Not linked',
            tone: link.linked ? StatusTone.success : StatusTone.neutral,
            text: link.linked
                ? 'Linked on ${formatDate(link.linkedAt) ?? 'an earlier day'}$used. You can sign in with Google.'
                : "Link a Google account to sign in with it. PrintBot keeps only the account's id: not your Google email, name or photo.",
          ),
          PbTextField(
            label: 'Your PrintBot password',
            controller: _password,
            password: true,
            autofillHints: const [AutofillHints.password],
            hint: '${link.linked ? 'Needed to unlink.' : 'Needed to link.'} $_setPasswordHint',
          ),
          if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
          if (link.linked)
            PbButton(
              label: 'Unlink Google account',
              variant: ButtonVariant.destructiveSecondary,
              size: ButtonSize.lg,
              fullWidth: true,
              loading: _pending,
              onPressed: missing ? null : _unlink,
            )
          else ...[
            GoogleButton(label: 'Continue with Google', loading: _pending, onPressed: missing ? null : _link),
            if (missing) const PbText('Enter your password first.', variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center),
          ],
        ], 16)),
      ),
    );
  }
}
