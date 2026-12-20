import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import '../../ui/dialogs.dart';
import '../navigation.dart';
import '../preferences.dart';

/// What this phone unlocks with, in its own words (expoPrintbotApp lib/auth/biometrics.ts `biometricKind`). Android
/// only says which sensors it has, not which one is set up, so a phone with both gets both names.
class BiometricKind {
  const BiometricKind(this.name, {this.face = false});

  /// As it reads in a sentence: "Unlock with your fingerprint".
  final String name;
  final bool face;
}

class BiometricsState {
  const BiometricsState({this.enabled = false, this.account, this.lockedName});
  final bool enabled;

  /// Which account turned it on (user id), so another account never inherits it.
  final String? account;

  /// First name of that account, for "Welcome back, Ananya" on the unlock screen (nothing secret).
  final String? lockedName;
}

/// Biometric unlock of the stored session (expoPrintbotApp lib/auth/biometrics.ts + the auth store's
/// biometricsEnabled/biometricAccount). Nothing secret is stored: biometrics only guard the session already in secure
/// storage. The preference lives in shared_preferences.
class BiometricsController extends Notifier<BiometricsState> {
  static const _enabledKey = 'printbot.biometrics_enabled';
  static const _accountKey = 'printbot.biometrics_account';
  static const _nameKey = 'printbot.biometrics_name';

  /// Swappable in tests.
  static LocalAuthentication auth = LocalAuthentication();

  @override
  BiometricsState build() {
    final prefs = ref.read(preferencesProvider);
    return BiometricsState(enabled: prefs.getBool(_enabledKey) ?? false, account: prefs.getString(_accountKey), lockedName: prefs.getString(_nameKey));
  }

  void _save(BiometricsState next) {
    state = next;
    final prefs = ref.read(preferencesProvider);
    prefs.setBool(_enabledKey, next.enabled);
    next.account == null ? prefs.remove(_accountKey) : prefs.setString(_accountKey, next.account!);
    next.lockedName == null ? prefs.remove(_nameKey) : prefs.setString(_nameKey, next.lockedName!);
  }

  void setEnabledFlag(bool enabled, {String? account, String? name}) =>
      _save(BiometricsState(enabled: enabled, account: enabled ? (account ?? state.account) : null, lockedName: enabled ? (name ?? state.lockedName) : null));

  Future<bool> isAvailable() async {
    try {
      return await auth.isDeviceSupported() && await auth.canCheckBiometrics && (await auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<BiometricKind> kind() async {
    final types = await auth.getAvailableBiometrics().catchError((_) => <BiometricType>[]);
    final face = types.contains(BiometricType.face);
    final fingerprint = types.contains(BiometricType.fingerprint) || types.contains(BiometricType.strong) || types.contains(BiometricType.weak);
    if (face && fingerprint) return const BiometricKind('fingerprint or face');
    return face ? const BiometricKind('your face', face: true) : const BiometricKind('your fingerprint');
  }

  /// The system fingerprint/face sheet, worded as Expo's (`promptMessage` as the title, `cancelLabel` on the button,
  /// nothing else). On Android the plugin puts the reason in the description and its own "Authentication required" /
  /// "Verify identity" above it; the title and an empty subtitle replace those, and the reason is an invisible character
  /// because the plugin refuses an empty one (Android hides an empty subtitle, not the description line).
  Future<bool> authenticate(String title, {String cancelLabel = 'Cancel'}) async {
    final android = defaultTargetPlatform == TargetPlatform.android;
    try {
      return await auth.authenticate(
        localizedReason: android ? '\u200B' : title,
        biometricOnly: true,
        authMessages: [AndroidAuthMessages(signInTitle: title, signInHint: '', cancelButton: cancelLabel)],
      );
    } catch (_) {
      return false;
    }
  }

  /// The Account setting: turning it on asks for the fingerprint/face first; turning it off just forgets it.
  Future<bool> setEnabled(bool enabled, {required String? account, String? name}) async {
    if (!enabled) {
      setEnabledFlag(false);
      return true;
    }
    final kind = await this.kind();
    final ok = await authenticate('Unlock with ${kind.name}');
    if (ok) setEnabledFlag(true, account: account, name: name);
    return ok;
  }

  /// After a password (+ two-step) sign-in (`completeSignIn`): keep biometric unlock only if it belongs to this account,
  /// otherwise offer to turn it on. Awaited before the account's home opens, as the Expo app holds the sign-in screen.
  Future<void> afterSignIn({required String? account, required String firstName}) async {
    if (state.enabled && state.account != null && account != null && state.account != account) setEnabledFlag(false);
    if (state.enabled) {
      if (state.account == null && account != null) setEnabledFlag(true, account: account, name: firstName);
      // Keep the name current for the unlock screen.
      if (firstName.isNotEmpty && state.lockedName != firstName) setEnabledFlag(true, account: account, name: firstName);
      return;
    }
    if (!await isAvailable()) return;
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    final kind = await this.kind();
    if (!context.mounted) return;
    // The Expo app's native Alert (Not now / Enable).
    final enable = await confirmAction(
      context,
      title: 'Unlock with ${kind.name}?',
      message: 'Use ${kind.name} to open PrintBot next time. Your password is never stored on this phone.',
      confirmLabel: 'Enable',
      cancelLabel: 'Not now',
    );
    if (!enable) return;
    if (await authenticate('Unlock with ${kind.name}')) setEnabledFlag(true, account: account, name: firstName);
  }
}

final biometricsProvider = NotifierProvider<BiometricsController, BiometricsState>(BiometricsController.new);
