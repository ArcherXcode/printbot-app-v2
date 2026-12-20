import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/push/push.dart';
import '../../../core/push/push_platform.dart' show pushPlatformProvider;
import '../../../ui/ui.dart';

/// Account → Preferences → Notifications (expoPrintbotApp components/account/AccountScreen.tsx): a switch that shows
/// whether the phone lets PrintBot notify. On asks for the permission and registers this phone; once the phone has
/// decided (or to turn it off) it opens PrintBot's page in Settings, the only place that can change it. The state is
/// read again when the app comes back to the front (Expo `useAppPermissions`).
class NotificationsRow extends ConsumerStatefulWidget {
  const NotificationsRow({super.key});

  @override
  ConsumerState<NotificationsRow> createState() => _NotificationsRowState();
}

class _NotificationsRowState extends ConsumerState<NotificationsRow> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Read when the screen opens and whenever the app comes back to the front (from Settings, say).
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(ref.read(pushPermissionProvider.notifier).check()));
    unawaited(ref.read(pushPermissionProvider.notifier).check());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool next, PushPermission permission) async {
    if (!next || (!permission.canAskAgain && !permission.granted)) {
      // iOS and Android only let the person change this in Settings once decided.
      await ref.read(pushPlatformProvider).openSettings().catchError((Object _) {});
      return;
    }
    final notifier = ref.read(pushPermissionProvider.notifier);
    final result = await notifier.request();
    if (result.granted) unawaited(ref.read(pushControllerProvider).registerForPushNotifications());
    unawaited(notifier.check());
  }

  @override
  Widget build(BuildContext context) {
    final permission = ref.watch(pushPermissionProvider).value ?? PushPermission.unknown;
    final pushOn = permission.granted;
    return ListRow(
      icon: LucideIcons.bell,
      iconTone: TileTone.brand,
      title: 'Notifications',
      subtitle: pushOn ? null : (permission.canAskAgain ? 'Turn on to hear when an order is ready.' : "Off in your phone's Settings."),
      trailing: PbSwitch(semanticLabel: 'Notifications', value: pushOn, onChanged: (next) => _toggle(next, permission)),
    );
  }
}
