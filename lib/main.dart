import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/preferences.dart';
import 'core/router.dart';
import 'core/theme/app_theme.dart';
import 'core/order_link.dart';
import 'core/push/push_bridge.dart';
import 'core/quick_actions.dart';
import 'core/share/shared_files.dart';
import 'features/session_cleanup.dart';
import 'screens/customer/account/theme_mode.dart';
import 'ui/feedback.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the status and navigation bars on every Android version (15+ does it anyway): screens pad themselves
  // with the system insets (the tab bar sits above the gesture handle), and the bars stay transparent, without the
  // grey scrim Android otherwise puts behind three-button navigation.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
  ));
  final preferences = await SharedPreferences.getInstance();
  runApp(ProviderScope(
    overrides: [preferencesProvider.overrideWithValue(preferences)],
    // Lets sign-out drop every cached query (features/session_cleanup.dart).
    observers: [liveProviders],
    child: const PrintBotApp(),
  ));
}

class PrintBotApp extends ConsumerWidget {
  const PrintBotApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'PrintBot',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      // Account → Appearance: follow the phone, or always light or dark.
      themeMode: ref.watch(appearanceProvider).themeMode,
      routerConfig: router,
      // Files shared from other apps open "Print shared files" (ShareIntentBridge); toasts float above every screen.
      builder: (context, child) => SessionCleanup(
        child: OrderLinkOpener(
          router: router,
          child: PushNotificationsBridge(
            router: router,
            child: HomeScreenShortcuts(router: router, child: ShareIntentBridge(router: router, child: ToastHost(child: child!))),
          ),
        ),
      ),
    );
  }
}
