import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/preferences.dart';

/// Account → Appearance (expoPrintbotApp lib/store/theme-store.ts): follow the phone, or always light or dark. Kept on
/// the phone (`shared_preferences`, like the Expo app's AsyncStorage `printbot-theme`) and not cleared at sign-out.
enum AppearanceMode {
  system('System'),
  light('Light'),
  dark('Dark');

  const AppearanceMode(this.label);
  final String label;

  /// What `MaterialApp.themeMode` takes.
  ThemeMode get themeMode => switch (this) {
        AppearanceMode.system => ThemeMode.system,
        AppearanceMode.light => ThemeMode.light,
        AppearanceMode.dark => ThemeMode.dark,
      };

  static AppearanceMode parse(String? value) => AppearanceMode.values.firstWhere((mode) => mode.name == value, orElse: () => AppearanceMode.system);
}

class AppearanceController extends Notifier<AppearanceMode> {
  static const storageKey = 'printbot.theme';

  @override
  AppearanceMode build() => AppearanceMode.parse(ref.read(preferencesProvider).getString(storageKey));

  void set(AppearanceMode mode) {
    if (mode == state) return;
    state = mode;
    ref.read(preferencesProvider).setString(storageKey, mode.name);
  }
}

/// The app-wide appearance. `main.dart` applies it: `themeMode: ref.watch(appearanceProvider).themeMode`.
final appearanceProvider = NotifierProvider<AppearanceController, AppearanceMode>(AppearanceController.new);
