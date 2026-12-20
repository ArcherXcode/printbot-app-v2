import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/config.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'widgets/admin_rows.dart';

const _workerLabels = {'expiry': 'Expiry', 'payment': 'Payments', 'notification': 'Notifications', 'queue': 'Queue', 'settlement': 'Payouts'};
const _queueLabels = {'notifications': 'Notifications', 'push': 'Push', 'refunds': 'Refunds', 'queue': 'Order queue'};
const _counterLabels = {'orders': 'Orders', 'payments': 'Payments', 'refunds_pending': 'Refunds pending'};
const _counterIcons = {'orders': LucideIcons.receipt_text, 'payments': LucideIcons.credit_card, 'refunds_pending': LucideIcons.rotate_ccw};

/// How many checks fail (database, Redis, each worker), plus one when the API itself reports it is degraded.
int failingChecks(Json health) {
  final workers = asJson(health['workers']).values.map(asJson);
  final failing = [asJson(health['database'])['ok'] == false, asJson(health['redis'])['ok'] == false, ...workers.map((worker) => worker['ok'] != true)].where((bad) => bad).length;
  return failing + (health['status'] != 'ok' ? 1 : 0);
}

String systemHeadline(Json? health) {
  if (health == null) return 'System health';
  final down = failingChecks(health);
  return down == 0 ? 'All systems healthy' : (down == 1 ? '1 check needs attention' : '$down checks need attention');
}

/// System health (expoPrintbotApp app/(private)/(tabs)/(admin-more)/system.tsx, §6): API, database, Redis, worker
/// heartbeats, queues, counters and the app's version. Refreshes every 30 s.
class AdminSystemScreen extends ConsumerWidget {
  const AdminSystemScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(systemHealthProvider);
    final counters = ref.watch(systemCountersProvider);
    final data = health.value;
    final counterData = counters.value;
    final queues = asJsonList(counterData?['queues']);
    final counterStats = [
      if (counterData != null)
        for (final entry in counterData.entries)
          if (entry.value is num || entry.value is String)
            StatSpec(
              label: _counterLabels[entry.key] ?? entry.key.replaceAll('_', ' '),
              value: entry.value is num ? jsNumber(entry.value as num) : '${entry.value}',
              icon: _counterIcons[entry.key] ?? LucideIcons.hash,
              tone: entry.key == 'refunds_pending' && (toFiniteNumber(entry.value) ?? 0) > 0 ? TileTone.warning : TileTone.brand,
            ),
    ];

    Widget ok(Object? value) {
      final healthy = value == true;
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: Pill(key: ValueKey(healthy), label: healthy ? 'Healthy' : 'Down', tone: healthy ? StatusTone.success : StatusTone.danger),
      );
    }

    final timestamp = asString(data?['timestamp']);
    // The page starts with a headed section, so nothing overlaps the hero.
    final hero = BrandHero(
      icon: LucideIcons.activity,
      eyebrow: 'Platform',
      title: systemHeadline(data),
      subtitle: timestamp != null ? 'Checked ${formatAdminShort(timestamp)}' : null,
      overlap: false,
    );

    final Widget body;
    if (health.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (health.failed || data == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        icon: LucideIcons.server,
        title: "Couldn't reach the API.",
        message: health.error != null ? asApiError(health.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(systemHealthProvider),
      );
    } else {
      final database = asJson(data['database']);
      final redis = asJson(data['redis']);
      final apiOk = data['status'] == 'ok';
      body = Column(key: const ValueKey('content'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        StaggeredIn(
          index: 0,
          child: ListSection(header: 'Services', flat: true, children: [
            ListRow(icon: LucideIcons.globe, title: 'API', trailing: Pill(label: apiOk ? 'Healthy' : 'Degraded', tone: apiOk ? StatusTone.success : StatusTone.warning)),
            ListRow(icon: LucideIcons.database, title: 'Database', value: database['latency_ms'] != null ? '${database['latency_ms']} ms' : null, trailing: ok(database['ok'])),
            ListRow(icon: LucideIcons.zap, title: 'Redis', value: redis['latency_ms'] != null ? '${redis['latency_ms']} ms' : null, trailing: ok(redis['ok'])),
          ]),
        ),
        StaggeredIn(
          index: 1,
          child: ListSection(header: 'Workers', flat: true, footer: 'A worker is healthy when its heartbeat is recent.', children: [
            for (final entry in asJson(data['workers']).entries)
              Builder(builder: (context) {
                final worker = asJson(entry.value);
                final seen = asString(worker['last_seen']);
                return ListRow(
                  title: _workerLabels[entry.key] ?? entry.key,
                  subtitle: seen != null ? 'Last heartbeat ${relativeTime(seen).toLowerCase()}' : 'No heartbeat',
                  trailing: ok(worker['ok']),
                );
              }),
          ]),
        ),
      ], 24));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'System health',
      brandHeader: hero,
      brandOverlap: false,
      onRefresh: () async {
        ref.invalidate(systemHealthProvider);
        ref.invalidate(systemCountersProvider);
        try {
          await Future.wait([ref.read(systemHealthProvider.future), ref.read(systemCountersProvider.future)]);
        } catch (_) {
          // The screen shows the error.
        }
      },
      children: [
        SmoothSwitcher(child: body),
        if (queues.isNotEmpty)
          ListSection(
            header: 'Queues',
            flat: true,
            footer: 'Pending = delivered to a worker but not yet acknowledged. Dead letters failed every retry.',
            children: [
              for (final queue in queues)
                Builder(builder: (context) {
                  final dead = toFiniteNumber(queue['dead_letters']) ?? 0;
                  return ListRow(
                    title: _queueLabels['${queue['name']}'] ?? '${queue['name']}',
                    subtitle: '${queue['pending']} pending',
                    trailing: dead > 0 ? Pill(label: '${jsNumber(dead)} dead letters', tone: StatusTone.danger) : const Pill(label: 'Clear', tone: StatusTone.success),
                  );
                }),
            ],
          ),
        if (counterStats.isNotEmpty) Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const SectionTitle('Counters'), StatGrid(stats: counterStats)]),
        ListSection(header: 'This app', flat: true, children: [
          const ListRow(title: 'Version', value: appVersion == '' ? '—' : appVersion),
          ListRow(title: 'API', subtitle: AppConfig.apiBaseUrl),
        ]),
      ],
    );
  }
}
