import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small, non-sensitive settings kept on the phone (the chosen place, recent places). Loaded before the app starts
/// (`main.dart` overrides this), so screens read them without waiting. Tokens never go here: see TokenStore.
final preferencesProvider = Provider<SharedPreferences>(
  (ref) => throw StateError('preferencesProvider is set in main() with the loaded SharedPreferences'),
);

/// False until the getting-started screen has been passed once (expoPrintbotApp lib/store/ui-store.ts `isFirstLaunch`).
class WelcomeSeen extends Notifier<bool> {
  static const _key = 'printbot.welcome_seen';

  @override
  bool build() => ref.read(preferencesProvider).getBool(_key) ?? false;

  void markSeen() {
    state = true;
    ref.read(preferencesProvider).setBool(_key, true);
  }
}

final welcomeSeenProvider = NotifierProvider<WelcomeSeen, bool>(WelcomeSeen.new);
