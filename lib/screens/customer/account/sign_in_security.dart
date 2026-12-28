import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ui/private_screen.dart';
import '../../../core/api/api_error.dart';
import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/auth/google_sign_in.dart';
import '../../../features/auth/google_widgets.dart';
import '../../../features/auth/methods_api.dart';
import '../../../features/auth/platform_credentials.dart';
import '../../../features/auth/security_unlock.dart';
import '../../../features/device/device_model.dart';
import '../../../ui/ui.dart';

/// Account → Sign-in and security: the sheets for passkeys, recovery codes and the Google account
/// (reactPrintbotDashboard src/modules/users/components/PasskeysSheet.tsx, RecoveryCodes.tsx, GoogleAccountSheet.tsx;
/// API in docs/sign-in-methods.md). None of them asks for the password: the security settings are unlocked once, in
/// their own sheet (features/auth/security_unlock.dart), and lock again when the app is left. Each change reloads the
/// account's methods so the rows behind the sheet follow.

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

// ---------------------------------------------------------------------------------------------------------------
// Passkeys
// ---------------------------------------------------------------------------------------------------------------

/// Passkeys: the account's list (tap one to rename or remove it) and adding one on this phone.
Future<void> showPasskeysSheet(BuildContext context, WidgetRef ref) async {
  if (!await ensureSecurityUnlocked(context, ref, passkey: true) || !context.mounted) return;
  await showPbSheet<void>(context, title: 'Passkeys', cancelLabel: 'Close', builder: (_) => const _PasskeysBody());
}

class _PasskeysBody extends ConsumerStatefulWidget {
  const _PasskeysBody();

  @override
  ConsumerState<_PasskeysBody> createState() => _PasskeysBodyState();
}

class _PasskeysBodyState extends ConsumerState<_PasskeysBody> {
  final _name = TextEditingController();
  String? _error;
  bool _adding = false;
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
    super.dispose();
  }

  void _fail(String error) {
    Haptics.error();
    setState(() {
      _error = error;
      _shake++;
    });
  }

  Future<void> _add() async {
    if (_adding) return;
    final name = _name.text.trim();
    if (name.isEmpty) return _fail('Give the passkey a name, so you can tell it apart later.');
    setState(() {
      _adding = true;
      _error = null;
    });
    final api = ref.read(methodsApiProvider);
    final phone = ref.read(platformCredentialsProvider);
    final unlock = ref.read(securityUnlockProvider.notifier);
    try {
      final ceremony = await withPasskeyProof(context, ref, api.registrationOptions);
      if (ceremony == null) return;
      final credential = await unlock.hold(() => phone.createPasskey(ceremony.publicKey));
      await api.register(ceremony.ceremonyId, name, credential);
      Haptics.success();
      Toasts.success('Passkey added', description: 'You can now sign in with it, no password needed.');
      ref.invalidate(signInMethodsProvider);
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      if (mounted) _fail(error.message);
    } on ApiError catch (error) {
      if (mounted) _fail(error.message);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _manage(Passkey passkey) => showActionSheet(context, title: passkey.name, options: [
        SheetOption('Rename', () => showRenamePasskeySheet(context, passkey)),
        SheetOption('Remove', () => showRemovePasskeySheet(context, passkey), destructive: true),
      ]);

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(signInMethodsProvider);
    final passkeys = query.value?.passkeys ?? const <Passkey>[];
    final supported = ref.watch(platformCredentialsProvider).passkeysSupported;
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
              onPressed: () => _manage(passkey),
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
              if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
              PbButton(label: 'Add passkey', icon: LucideIcons.plus, size: ButtonSize.lg, fullWidth: true, loading: _adding, onPressed: _add),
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

/// Remove a passkey.
Future<void> showRemovePasskeySheet(BuildContext context, Passkey passkey) =>
    showPbSheet<void>(context, title: 'Remove “${passkey.name}”?', builder: (_) => _RemoveBody(passkey: passkey));

class _RemoveBody extends ConsumerStatefulWidget {
  const _RemoveBody({required this.passkey});
  final Passkey passkey;

  @override
  ConsumerState<_RemoveBody> createState() => _RemoveBodyState();
}

class _RemoveBodyState extends ConsumerState<_RemoveBody> {
  String? _error;
  bool _removing = false;
  int _shake = 0;

  void _fail(String message) {
    if (!mounted) return;
    Haptics.error();
    setState(() {
      _error = message;
      _shake++;
    });
  }

  Future<void> _remove() async {
    if (_removing) return;
    setState(() {
      _removing = true;
      _error = null;
    });
    final api = ref.read(methodsApiProvider);
    try {
      final removed = await withPasskeyProof(context, ref, (proof) async {
        await api.remove(widget.passkey.id, proof);
        return true;
      });
      if (removed == null) return;
      ref.invalidate(signInMethodsProvider);
      Haptics.success();
      Toasts.success('Passkey removed', description: '“${widget.passkey.name}” can no longer sign you in.');
      if (mounted) Navigator.of(context).pop();
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      _fail(error.message);
    } on ApiError catch (error) {
      _fail(error.message);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: Shake(
          trigger: _shake == 0 ? null : _shake,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            const PbText('It will no longer sign you in. You can add it again later.', variant: TextVariant.callout, tone: TextTone.textSecondary),
            if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
            PbButton(label: 'Remove passkey', variant: ButtonVariant.destructive, size: ButtonSize.lg, fullWidth: true, loading: _removing, onPressed: _remove),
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
    await copySecret(widget.codes.join('\n'));
    Haptics.success();
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) => PrivateScreen(child: _content(context));

  Widget _content(BuildContext context) {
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

/// Recovery codes of an account with an authenticator app: how many are left, and making a new set.
Future<void> showRecoveryCodesSheet(BuildContext context, WidgetRef ref) async {
  if (!await ensureSecurityUnlocked(context, ref) || !context.mounted) return;
  await showPbSheet<void>(context, title: 'Recovery codes', cancelLabel: 'Close', builder: (_) => const _RecoveryBody());
}

class _RecoveryBody extends ConsumerStatefulWidget {
  const _RecoveryBody();

  @override
  ConsumerState<_RecoveryBody> createState() => _RecoveryBodyState();
}

class _RecoveryBodyState extends ConsumerState<_RecoveryBody> {
  List<String>? _codes;
  String? _error;
  bool _making = false;
  int _shake = 0;

  Future<void> _make() async {
    if (_making) return;
    setState(() {
      _making = true;
      _error = null;
    });
    try {
      final made = await withPassword(context, ref, ref.read(methodsApiProvider).makeRecoveryCodes);
      if (made == null) return;
      Haptics.success();
      ref.invalidate(signInMethodsProvider);
      if (mounted) setState(() => _codes = made.codes);
    } on ApiError catch (error) {
      if (mounted) {
        Haptics.error();
        setState(() {
          _error = error.message;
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

/// Linking a Google account to sign in with it, or unlinking it. Both need the settings unlocked with the password: an account is only ever linked
/// by its signed-in holder (never because an email matches), and it stops using Google only once its holder knows the
/// password.
Future<void> showGoogleAccountSheet(BuildContext context, WidgetRef ref) async {
  if (!await ensureSecurityUnlocked(context, ref) || !context.mounted) return;
  await showPbSheet<void>(context, title: 'Google account', cancelLabel: 'Close', builder: (_) => const _GoogleBody());
}

class _GoogleBody extends ConsumerStatefulWidget {
  const _GoogleBody();

  @override
  ConsumerState<_GoogleBody> createState() => _GoogleBodyState();
}

class _GoogleBodyState extends ConsumerState<_GoogleBody> {
  String? _error;
  bool _pending = false;
  int _shake = 0;

  Future<void> _run(Future<void> Function() change) async {
    if (_pending) return;
    setState(() {
      _pending = true;
      _error = null;
    });
    try {
      await change();
      ref.invalidate(signInMethodsProvider);
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ApiError catch (error) {
      if (mounted) {
        Haptics.error();
        setState(() {
          _error = error.message;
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
        final token = await ref.read(securityUnlockProvider.notifier).hold(() => requestGoogleIdToken(context, ref, config));
        if (token == null || !mounted) return;
        final api = ref.read(methodsApiProvider);
        if (await withPassword(context, ref, (password) => api.linkGoogle(token, password)) == null) return;
        Haptics.success();
        Toasts.success('Google account linked', description: 'You can now sign in with Google.');
      });

  Future<void> _unlink() => _run(() async {
        if (await withPassword(context, ref, ref.read(methodsApiProvider).unlinkGoogle) == null) return;
        Haptics.success();
        Toasts.success('Google account unlinked', description: 'It can no longer sign you in.');
      });

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(signInMethodsProvider).value?.google ?? const GoogleLink();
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
          if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
          if (link.linked)
            PbButton(
              label: 'Unlink Google account',
              variant: ButtonVariant.destructiveSecondary,
              size: ButtonSize.lg,
              fullWidth: true,
              loading: _pending,
              onPressed: _unlink,
            )
          else
            GoogleButton(label: 'Continue with Google', loading: _pending, onPressed: _link),
        ], 16)),
      ),
    );
  }
}
