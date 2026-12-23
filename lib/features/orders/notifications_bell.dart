import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/offline/cache_policy.dart';
import '../../core/offline/read_through.dart';
import '../../ui/ui.dart';
import 'common.dart';

/// `GET /notifications/history?page=1&limit=…` (contract v2 §5), newest first, for every role. The bell asks for 20,
/// the Notifications screen for 30 more each time "Show older" is tapped (at most 100).
final notificationHistoryProvider = FutureProvider.autoDispose.family<PageOf<Json>, int>(
  (ref, limit) {
    final api = ref.watch(apiClientProvider);
    return readThrough(
      ref,
      notificationsSlot(limit),
      () async => PageOf.fromJson(await api.get('/notifications/history', query: {'page': 1, 'limit': limit}), (json) => json),
      encode: encodeJsonPage,
      decode: decodeJsonPage,
    );
  },
  retry: queryRetry,
);

CacheSlot notificationsSlot(int limit) => CacheSlot(CacheKind.notifications, '$limit');

/// Bell for a brand header's top row (expoPrintbotApp components/notifications/NotificationsBell.tsx, and the same bell
/// drawn inline by the customer Home and the shop board): opens Notifications, with a dot while any of the newest 20
/// are unread. Checks again every minute while it's on screen, and when the app comes back to the front.
class NotificationsBell extends ConsumerStatefulWidget {
  const NotificationsBell({super.key});

  @override
  ConsumerState<NotificationsBell> createState() => _NotificationsBellState();
}

class _NotificationsBellState extends ConsumerState<NotificationsBell> with ReloadOnResume {
  Timer? _poll;

  @override
  void reloadOnResume() => ref.invalidate(notificationHistoryProvider(20));

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && screenIsLive(context)) ref.invalidate(notificationHistoryProvider(20));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(notificationHistoryProvider(20)).value?.items ?? const [];
    final hasUnread = items.any((item) => item['read_at'] == null);
    return PbIconButton(
      icon: LucideIcons.bell,
      tone: IconButtonTone.onBrand,
      label: hasUnread ? 'Notifications, unread updates' : 'Notifications',
      badge: hasUnread,
      onPressed: () => context.push('/notifications'),
    );
  }
}
