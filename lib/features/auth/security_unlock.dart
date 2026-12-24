import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'methods_api.dart';
import 'platform_credentials.dart';

/// What opened the security settings: the password (kept in memory only), or one of the account's passkeys (which
/// proves it's them for passkey changes only: the server wants the password for everything else).
class SecurityUnlock {
  const SecurityUnlock._({this.password, this.byPasskey = false});
  static const locked = SecurityUnlock._();

  final String? password;
  final bool byPasskey;
  bool get isLocked => password == null && !byPasskey;

  // Never the password, whatever prints this.
  @override
  String toString() => 'SecurityUnlock(${isLocked ? 'locked' : (byPasskey ? 'passkey' : 'password')})';
}

/// The security settings' lock. The password is asked for once, in its own sheet, and then every security setting can
/// be changed until the app is closed or minimised, or the person signs out. The password never touches storage.
class SecurityUnlockController extends Notifier<SecurityUnlock> {
  PasskeyProof? _proof;
  int _holds = 0;
  DateTime? _hiddenAt;

  /// How long one of our own system screens (Google's account picker, a passkey sheet) may cover the app before it counts
  /// as having left it.
  static const _holdLimit = Duration(minutes: 2);

  @override
  SecurityUnlock build() {
    final lifecycle = AppLifecycleListener(
      onHide: () {
        _hiddenAt = DateTime.now();
        if (_holds == 0) lock();
      },
      onShow: () {
        final hidden = _hiddenAt;
        _hiddenAt = null;
        if (hidden != null && DateTime.now().difference(hidden) > _holdLimit) lock();
      },
    );
    ref.onDispose(lifecycle.dispose);
    ref.listen(sessionProvider.select((session) => session.status), (_, next) {
      if (next != SessionStatus.signedIn) lock();
    });
    return SecurityUnlock.locked;
  }

  void lock() {
    _proof = null;
    if (!state.isLocked) state = SecurityUnlock.locked;
  }

  /// Checks the password with PrintBot, then opens the settings. The server has no call that only checks a password, so
  /// this asks for passkey options with it (the password is checked first; the options are not used and expire). A
  /// server without passkeys checks it at the first change instead ([withPassword] asks again when it was wrong).
  Future<void> unlockWithPassword(String password) async {
    final methods = await ref.read(signInMethodsProvider.future).then<SignInMethods?>((methods) => methods, onError: (Object _) => null);
    if (methods?.passkeysAvailable ?? false) {
      try {
        await ref.read(methodsApiProvider).registrationOptions(PasswordProof(password));
      } on ApiError catch (error) {
        // 400: the password was right, but no more passkeys can be added (or the email isn't confirmed).
        if (error.status != 400) rethrow;
      }
    }
    state = SecurityUnlock._(password: password);
  }

  Future<void> unlockWithPasskey() async {
    _proof = await _askPasskey();
    state = const SecurityUnlock._(byPasskey: true);
  }

  Future<PasskeyProof> _askPasskey() async {
    final api = ref.read(methodsApiProvider);
    final ceremony = await api.reauthOptions();
    final credential = await hold(() => ref.read(platformCredentialsProvider).getPasskey(ceremony.publicKey));
    return api.reauth(ceremony.ceremonyId, credential);
  }

  /// Proof for a passkey change: the password, or a passkey (its proof works once: the next change asks for it again).
  Future<HolderProof> passkeyProof() async {
    if (state.password case final password?) return PasswordProof(password);
    final proof = _proof;
    _proof = null;
    return proof ?? await _askPasskey();
  }

  /// Runs one of our own system screens, which hides the app without the person having left it.
  Future<T> hold<T>(Future<T> Function() run) async {
    _holds++;
    try {
      return await run();
    } finally {
      _holds--;
    }
  }
}

final securityUnlockProvider = NotifierProvider<SecurityUnlockController, SecurityUnlock>(SecurityUnlockController.new);

/// Opens the security settings if they are locked: the "Enter your password" sheet. True once open, false when closed.
/// [passkey]: one of the account's passkeys will do (passkey changes).
Future<bool> ensureSecurityUnlocked(BuildContext context, WidgetRef ref, {bool passkey = false, String? error}) async {
  final unlock = ref.read(securityUnlockProvider);
  if (unlock.password != null || (passkey && unlock.byPasskey)) return true;
  final opened = await showPbSheet<bool>(context, title: 'Enter your password', builder: (_) => _UnlockBody(passkey: passkey, error: error));
  return opened ?? false;
}

/// Runs a change that needs the password: asks for it first when the settings are locked (again after the app was
/// minimised), and once more when PrintBot refuses it. Null when the person closed the sheet.
Future<T?> withPassword<T>(BuildContext context, WidgetRef ref, Future<T> Function(String password) change) async {
  String? refused;
  while (true) {
    if (!context.mounted) return null;
    if (!await ensureSecurityUnlocked(context, ref, error: refused)) return null;
    final password = ref.read(securityUnlockProvider).password;
    if (password == null) return null;
    try {
      return await change(password);
    } on ApiError catch (error) {
      if (!isWrongPassword(error)) rethrow;
      ref.read(securityUnlockProvider.notifier).lock();
      refused = passwordErrorMessage(error);
    }
  }
}

/// As [withPassword], for adding and removing passkeys.
Future<T?> withPasskeyProof<T>(BuildContext context, WidgetRef ref, Future<T> Function(HolderProof proof) change) async {
  String? refused;
  while (true) {
    if (!context.mounted) return null;
    if (!await ensureSecurityUnlocked(context, ref, passkey: true, error: refused)) return null;
    final controller = ref.read(securityUnlockProvider.notifier);
    final proof = await controller.passkeyProof();
    try {
      return await change(proof);
    } on ApiError catch (error) {
      if (proof is! PasswordProof || !isWrongPassword(error)) rethrow;
      controller.lock();
      refused = passwordErrorMessage(error);
    }
  }
}

class _UnlockBody extends ConsumerStatefulWidget {
  const _UnlockBody({required this.passkey, this.error});
  final bool passkey;
  final String? error;

  @override
  ConsumerState<_UnlockBody> createState() => _UnlockBodyState();
}

class _UnlockBodyState extends ConsumerState<_UnlockBody> {
  final _password = TextEditingController();
  late String? _error = widget.error;
  bool _checking = false, _asking = false;
  int _shake = 0;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    Haptics.error();
    setState(() {
      _error = message;
      _shake++;
    });
  }

  Future<void> _run(Future<void> Function() unlock) async {
    try {
      await unlock();
      Haptics.success();
      if (mounted) Navigator.of(context).pop(true);
    } on CredentialCancelled {
      // Closed: nothing to say.
    } on CredentialFailed catch (error) {
      _fail(error.message);
    } on ApiError catch (error) {
      _fail(passwordErrorMessage(error));
    } finally {
      if (mounted) setState(() => _checking = _asking = false);
    }
  }

  void _unlock() {
    if (_checking || _asking) return;
    if (_password.text.isEmpty) return _fail('Enter your password.');
    setState(() {
      _checking = true;
      _error = null;
    });
    unawaited(_run(() => ref.read(securityUnlockProvider.notifier).unlockWithPassword(_password.text)));
  }

  void _usePasskey() {
    if (_checking || _asking) return;
    setState(() {
      _asking = true;
      _error = null;
    });
    unawaited(_run(ref.read(securityUnlockProvider.notifier).unlockWithPasskey));
  }

  @override
  Widget build(BuildContext context) {
    final methods = ref.watch(signInMethodsProvider).value;
    final passkey = widget.passkey && (methods?.passkeys.isNotEmpty ?? false) && ref.watch(platformCredentialsProvider).passkeysSupported;
    return Padding(
      padding: context.gutter,
      child: Shake(
        trigger: _shake == 0 ? null : _shake,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          Row(children: [
            const IconTile(LucideIcons.lock_keyhole, tone: TileTone.brand, size: 44, iconSize: 22),
            const SizedBox(width: 14),
            const Expanded(
              child: PbText('This unlocks your security settings until you close or leave the app.', variant: TextVariant.callout, tone: TextTone.textSecondary),
            ),
          ]),
          PbTextField(
            label: 'Password',
            controller: _password,
            password: true,
            autofocus: true,
            autofillHints: const [AutofillHints.password],
            error: _error,
            textInputAction: TextInputAction.done,
            onChanged: (_) => _error == null ? null : setState(() => _error = null),
            onSubmitted: (_) => _unlock(),
          ),
          PbButton(label: 'Unlock', size: ButtonSize.lg, fullWidth: true, loading: _checking, onPressed: _asking ? null : _unlock),
          if (passkey)
            PbButton(label: 'Use a passkey', icon: LucideIcons.key_round, variant: ButtonVariant.plain, fullWidth: true, loading: _asking, onPressed: _checking ? null : _usePasskey),
          if (methods?.google.linked ?? false)
            const PbText(
              'Signed up with Google and never set a password? Sign out, then choose “Forgot password?”.',
              variant: TextVariant.footnote,
              tone: TextTone.textTertiary,
              align: TextAlign.center,
            ),
        ], 16)),
      ),
    );
  }
}
