import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/offline/cache_policy.dart';
import '../../core/offline/network_status.dart';
import '../../core/offline/read_through.dart';
import '../../ui/ui.dart';
import '../session_cleanup.dart' show liveProviders;

/// The offline banner and the rule for actions that need PrintBot (docs/offline.md).

/// "7:25 pm", "yesterday, 7:25 pm" or "24 Dec, 7:25 pm".
String savedAtLabel(DateTime at, {DateTime? now}) {
  final local = at.toLocal();
  final today = now ?? DateTime.now();
  final days = DateTime(today.year, today.month, today.day).difference(DateTime(local.year, local.month, local.day)).inDays;
  final time = formatTime(local) ?? '';
  if (days <= 0) return time;
  if (days == 1) return 'yesterday, $time';
  return formatDateTime(local);
}

/// The first line of the banner: "You're offline · showing what was saved at 7:25 pm" (or "Can't reach PrintBot · …"
/// when the phone has a network but PrintBot doesn't answer).
String offlineHeadline(NetworkStatus network, DateTime savedAt, {DateTime? now}) =>
    "${network.deviceOffline ? "You're offline" : "Can't reach PrintBot"} · showing what was saved at ${savedAtLabel(savedAt, now: now)}";

/// The banner for a screen showing [slots], while PrintBot can't be reached and something is on screen; null
/// otherwise (put it in a screen's children as is). [note] says what can't be done meanwhile (by default, that the
/// screen updates by itself).
Widget? offlineNotice(WidgetRef ref, Iterable<CacheSlot> slots, {String? note = offlineUpdateNote, bool inset = true}) {
  final network = ref.watch(networkStatusProvider);
  final asOf = ref.watch(dataAsOfProvider);
  if (network.online) return null;
  final at = oldestAsOf(asOf, slots);
  if (at == null) return null;
  return OfflineBanner(headline: offlineHeadline(network, at), note: note, inset: inset);
}

class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.headline, this.note, this.inset = true});
  final String headline;
  final String? note;
  final bool inset;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: note == null
            ? PbBanner(key: const ValueKey('offline-banner'), inset: inset, tone: BannerTone.warning, icon: LucideIcons.cloud_off, text: headline)
            : PbBanner(key: const ValueKey('offline-banner'), inset: inset, tone: BannerTone.warning, icon: LucideIcons.cloud_off, title: headline, text: note!),
      );
}

/// Notes for the banner: what waits for the connection.
const offlineUpdateNote = "This updates by itself when you're back online.";
const customerOfflineNote = 'Paying, uploading and changes to orders need the internet.';
const shopOfflineNote = 'Accepting, printing, handing over and rejecting orders need the internet.';

/// Whether PrintBot can be reached now (for buttons that need it).
bool isOnline(WidgetRef ref) => ref.watch(networkStatusProvider).online;

/// An action that needs PrintBot (paying, accepting, printing, cancelling, uploading): refused at once while offline,
/// with what happened. Nothing is queued. True when it was refused.
bool refuseOffline(NetworkStatus network, String action, {String? result}) {
  if (network.online) return false;
  Toasts.error(
    network.deviceOffline ? "You're offline" : "Can't reach PrintBot",
    description: '$action needs an internet connection. ${result ?? 'Nothing was changed.'}',
  );
  return true;
}

/// Watches the connection for the whole app (put once at the root, main.dart): the phone's network state, a quiet
/// `/health` check every 15 s while offline (and on resume), and when PrintBot answers again every screen that
/// failed loads again (the saved copies refresh themselves).
class OfflineWatcher extends ConsumerStatefulWidget {
  const OfflineWatcher({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<OfflineWatcher> createState() => _OfflineWatcherState();
}

class _OfflineWatcherState extends ConsumerState<OfflineWatcher> {
  static const probeEvery = Duration(seconds: 15);
  StreamSubscription<bool>? _changes;
  AppLifecycleListener? _lifecycle;
  Timer? _probe;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    final source = ref.read(connectivitySourceProvider);
    if (source != null) {
      source.connected().then(_device, onError: (Object _) {});
      _changes = source.changes.listen(_device, onError: (Object _) {});
    }
    _lifecycle = AppLifecycleListener(onResume: () {
      if (mounted && ref.read(networkStatusProvider).offline) unawaited(_ping());
    });
  }

  @override
  void dispose() {
    _changes?.cancel();
    _lifecycle?.dispose();
    _probe?.cancel();
    super.dispose();
  }

  void _device(bool connected) {
    if (!mounted) return;
    ref.read(networkStatusProvider.notifier).device(connected);
    if (connected && !ref.read(networkStatusProvider).reachable) unawaited(_ping());
  }

  Future<void> _ping() async {
    if (_probing || ref.read(networkStatusProvider).deviceOffline) return;
    _probing = true;
    try {
      await ref.read(apiClientProvider).ping();
    } finally {
      _probing = false;
    }
  }

  void _schedule(NetworkStatus network) {
    if (network.online) {
      _probe?.cancel();
      _probe = null;
    } else {
      _probe ??= Timer.periodic(probeEvery, (_) {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (mounted && (lifecycle == null || lifecycle == AppLifecycleState.resumed)) unawaited(_ping());
      });
    }
  }

  /// Back online: whatever failed loads again.
  void _reloadFailed() {
    final container = ProviderScope.containerOf(context, listen: false);
    for (final provider in liveProviders.live) {
      try {
        final value = container.read(provider);
        if (value is AsyncValue && value.hasError && !value.isLoading) container.invalidate(provider);
      } catch (_) {
        // A provider that can't be read here is left alone.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(networkStatusProvider, (previous, next) {
      _schedule(next);
      if (previous != null && previous.offline && next.online) _reloadFailed();
    });
    return widget.child;
  }
}
