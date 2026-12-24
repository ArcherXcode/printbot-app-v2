import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/design/design_runtime.dart';
import 'core/preferences.dart';
import 'core/router.dart';
import 'core/theme/app_theme.dart';
import 'core/order_link.dart';
import 'core/push/push_bridge.dart';
import 'core/quick_actions.dart';
import 'core/share/shared_files.dart';
import 'features/chat/chat_availability.dart';
import 'features/offline/offline.dart';
import 'features/session_cleanup.dart';
import 'screens/customer/account/hide_bars.dart';
import 'screens/customer/account/theme_mode.dart';
import 'screens/sign_in_greeting.dart';
import 'ui/feedback.dart';
import 'ui/hiding_bars.dart';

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
  // The app's design (lib/core/design/design_runtime.dart): the last good design file, verified again, or the built-in
  // design. No network here: a new file is fetched after the first frame and applied at a later safe moment.
  final design = await DesignRuntime.start(preferences: preferences);
  runApp(ProviderScope(
    overrides: [preferencesProvider.overrideWithValue(preferences), designRuntimeProvider.overrideWithValue(design)],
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
    final design = ref.watch(designRuntimeProvider);
    // Settings → Scrolling.
    final hideBars = ref.watch(hideBarsProvider);
    // A new design is applied whole, at a safe moment (a resume after 30 s in the background): the themes are rebuilt
    // from it and every themed widget redraws; the screens and their state stay.
    return DesignUpdates(
      runtime: design,
      child: ListenableBuilder(
        listenable: design,
        builder: (context, _) => MaterialApp.router(
          title: 'PrintBot',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light, design.active),
          darkTheme: buildTheme(Brightness.dark, design.active),
          // Account → Appearance: follow the phone, or always light or dark.
          themeMode: ref.watch(appearanceProvider).themeMode,
          routerConfig: router,
          // Files shared from other apps open "Print shared files" (ShareIntentBridge); toasts float above every screen.
          // The connection is watched for the offline banner and the reload when it comes back (OfflineWatcher).
          builder: (context, child) => HideBarsSettings(
            header: hideBars.header,
            tabBar: hideBars.tabBar,
            child: SessionCleanup(
            child: OfflineWatcher(
              child: OrderLinkOpener(
                router: router,
                child: PushNotificationsBridge(
                  router: router,
                  // Whether this server has a live chat (Help's "Chat with us"), at start and on resume.
                  child: ChatAvailabilityWatcher(
                    child: HomeScreenShortcuts(router: router, child: ShareIntentBridge(router: router, child: SignInGreeting(child: ToastHost(child: child!)))),
                  ),
                ),
              ),
            ),
          )),
        ),
      ),
    );
  }
}
