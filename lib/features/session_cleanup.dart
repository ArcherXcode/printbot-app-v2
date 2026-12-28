import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;

import '../core/auth/session.dart';
import '../core/offline/network_status.dart';
import '../core/offline/offline_store.dart';
import '../core/preferences.dart';
import '../core/push/push.dart';
import '../core/push/push_platform.dart' show pushPlatformProvider;
import '../core/router.dart';
import '../core/share/shared_files.dart';
import '../screens/secure/legal/memory.dart';
import 'checkout/checkout_state.dart';
import 'discovery/location.dart' show discoveryStoreProvider;

/// Every provider currently alive in the app's container (Riverpod has no public "list them all"), so sign-out can
/// drop the cached ones. Passed to the root ProviderScope in main.dart.
final class LiveProviders extends ProviderObserver {
  LiveProviders();
  final _live = <ProviderBase<Object?>>{};

  Iterable<ProviderBase<Object?>> get live => List.unmodifiable(_live);

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) => _live.add(context.provider);

  @override
  void didUnmountProvider(ProviderObserverContext context) => _live.remove(context.provider);
}

final liveProviders = LiveProviders();

/// What happens when someone signs out (expoPrintbotApp lib/auth/session-cleanup.ts): the next person on this phone
/// starts without anything of theirs. Put once at the root of the app (main.dart).
///
/// - The checkout draft and its uploads go.
/// - Legal-document names held in memory go (device keys stay: they belong to the phone, not the session).
/// - Files shared from another app that this person already opened go; a batch that arrived behind the sign-in
///   screen waits for whoever signs in.
/// - Push registration state is reset (Expo `resetPushRegistrationState`), so whoever signs in next registers this
///   phone for themselves. Removing the token from the server happens before the session ends, where someone signs
///   out (`PushController.unregisterPushNotifications`).
/// - Every cached query is dropped (TanStack's `queryClient.clear()`), so a second account never sees the first
///   one's orders, notifications or payouts. Providers still in use simply load again (prefs-backed ones read the
///   same values back).
/// - The account's encrypted offline copy was already deleted by the session (docs/offline.md); the store and the
///   network state stay.
///
/// Where someone is and where they ordered last is forgotten by the discovery store itself (`forgetPerson`).
class SessionCleanup extends ConsumerStatefulWidget {
  const SessionCleanup({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SessionCleanup> createState() => _SessionCleanupState();
}

class _SessionCleanupState extends ConsumerState<SessionCleanup> with WidgetsBindingObserver {
  /// Whose order, places and last shop this phone holds (an account id). They stay when a session ends by itself, for
  /// the same person to carry on; anyone else starts without them.
  static const _ownerKey = 'printbot.data_owner';

  /// State that outlives a session: the session itself, how the app is wired, the share batch rule above, and push
  /// (the phone's notification services and permission; its registration state is reset below).
  late final Set<Object> _keep = {
    sessionProvider,
    signInMomentProvider,
    routerProvider,
    preferencesProvider,
    tokenStoreProvider,
    httpAdapterProvider,
    apiClientProvider,
    checkoutProvider,
    sharedFilesProvider,
    pushPlatformProvider,
    pushControllerProvider,
    pushPermissionProvider,
    offlineStoreProvider,
    networkStatusProvider,
    connectivitySourceProvider,
  };

  Timer? _dropCache;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.read(checkoutProvider.notifier).checkExpired();
  }

  /// Before the account's first screen is built.
  void _signedIn({required bool restored}) {
    final id = ref.read(sessionProvider).userId;
    if (id == null) return;
    final preferences = ref.read(preferencesProvider);
    final owner = preferences.getString(_ownerKey);
    if (owner == id) return;
    // Unknown (saved before this was kept): the session that was still open is the owner's.
    if (owner != null || !restored) {
      ref.read(checkoutProvider.notifier).clearDraft();
      ref.read(discoveryStoreProvider.notifier).forgetPerson();
    }
    preferences.setString(_ownerKey, id);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dropCache?.cancel();
    super.dispose();
  }

  void _signedOut() {
    ref.read(checkoutProvider.notifier).clearDraft();
    ref.read(legalDocNamesProvider.notifier).clear();
    final shared = ref.read(sharedFilesProvider);
    if (shared.shown || shared.handedOff) ref.read(sharedFilesProvider.notifier).clear();
    ref.read(pushControllerProvider).resetPushRegistrationState();
    // Once the signed-in screens have finished closing (the sign-in page slides in over ~300 ms; they stay mounted
    // until then), so nothing of theirs reloads with no session — invalidating one frame later sent their requests
    // again without a token (401s in the API log after every sign-out).
    _dropCache?.cancel();
    _dropCache = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      final container = ProviderScope.containerOf(context, listen: false);
      for (final provider in liveProviders.live) {
        if (!_keep.contains(provider)) container.invalidate(provider);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider.select((s) => s.status), (previous, next) {
      final wasIn = previous == SessionStatus.signedIn || previous == SessionStatus.locked;
      if (wasIn && next == SessionStatus.signedOut) _signedOut();
      if (next == SessionStatus.signedIn) _signedIn(restored: previous != SessionStatus.signedOut);
    });
    return widget.child;
  }
}
