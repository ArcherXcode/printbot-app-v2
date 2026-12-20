import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/push/push.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import '../../features/orders/notifications_bell.dart';

/// The app's version, as `pubspec.yaml` has it (Expo reads `expoConfig.version`; the app has no package-info plugin).

/// Admin "More" (expoPrintbotApp app/(private)/(tabs)/(admin-more)/more.tsx, §6 mobile), laid out like Overview: a
/// brand header → your account on a card overlapping it → Customers, Support, Shop fees, Coupons, Audit log, System as
/// grouped rows with icon tiles → sign out.
class AdminMoreScreen extends ConsumerWidget {
  const AdminMoreScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final ok = await confirmAction(context, title: 'Sign out?', message: 'You can sign back in any time.', confirmLabel: 'Sign out', destructive: true);
    if (!ok) return;
    Haptics.tap();
    // The router sends a signed-out session to sign-in.
    // This phone stops getting the account's pushes (Expo unregisters before signing out).
    await ref.read(pushControllerProvider).unregisterPushNotifications();
    await ref.read(sessionProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider.select((session) => session.user));
    final dashboard = ref.watch(adminDashboardProvider).value;
    final openTickets = toFiniteNumber(asJson(dashboard?['attention'])['open_tickets']);
    final hasOpen = openTickets != null && openTickets != 0;
    final name = personName(user['first_name'], user['last_name'], user['username']);
    final email = asString(user['email']);
    final greetingName = firstName(user['first_name']);

    final header = BrandHeader(
      leading: const Wordmark(onBrand: true),
      actions: const [NotificationsBell()],
      greeting: greetingName.isNotEmpty ? '${greeting()}, $greetingName' : greeting(),
      title: 'Admin tools',
      subtitle: 'People, platform settings and your account.',
    );

    var index = 0;
    Widget enter(Widget child) => StaggeredIn(index: index++, child: child);

    return PbScreen(
      navBar: NavBarStyle.none,
      title: 'More',
      brandHeader: header,
      children: [
        enter(ListSection(children: [
          ListRow(
            leading: Avatar(name: name, size: 44, tone: AvatarTone.brand),
            leadingWidth: 44,
            title: name,
            subtitle: email,
            onPressed: () => context.go('/more/account'),
            semanticHint: 'Opens your account settings',
          ),
        ])),
        enter(ListSection(header: 'People', children: [
          ListRow(icon: LucideIcons.users, iconTone: TileTone.brand, title: 'Customers', onPressed: () => context.go('/more/customers')),
          ListRow(
            icon: LucideIcons.life_buoy,
            iconTone: TileTone.brand,
            title: 'Support tickets',
            trailing: hasOpen ? Pill(label: '${jsNumber(openTickets)} open', tone: StatusTone.accent, dot: false) : null,
            chevron: true,
            semanticLabel: hasOpen ? 'Support tickets, ${jsNumber(openTickets)} open' : 'Support tickets',
            onPressed: () => context.go('/more/tickets'),
          ),
        ])),
        enter(ListSection(header: 'Platform', children: [
          ListRow(icon: LucideIcons.percent, iconTone: TileTone.success, title: 'Shop fees', subtitle: 'GST, payment processing and commission', onPressed: () => context.go('/more/fees')),
          ListRow(icon: LucideIcons.ticket_percent, iconTone: TileTone.success, title: 'Coupons', subtitle: 'PrintBot coupons and shop offers', onPressed: () => context.go('/more/coupons')),
          ListRow(icon: LucideIcons.scroll_text, iconTone: TileTone.neutral, title: 'Audit log', onPressed: () => context.go('/more/audit')),
          ListRow(icon: LucideIcons.activity, iconTone: TileTone.neutral, title: 'System health', onPressed: () => context.go('/more/system')),
        ])),
        enter(ListSection(footer: 'PrintBot $appVersion · Admin', children: [
          ListRow(icon: LucideIcons.log_out, iconTone: TileTone.danger, title: 'Sign out', destructive: true, chevron: false, onPressed: () => _signOut(context, ref)),
        ])),
      ],
    );
  }
}
