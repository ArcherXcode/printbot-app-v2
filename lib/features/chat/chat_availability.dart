import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import 'chat_api.dart';
import 'chat_models.dart';

final chatApiProvider = Provider<ChatApi>((ref) => ChatApi(ref.watch(apiClientProvider)));

/// Customers and shop owners chat; admins answer in the cPanel (the API refuses their token).
bool canChat(Role? role) => role == Role.user || role == Role.vendor;

/// Whether this server has a chat (contract 1): `config` is the server's when `GET /chat/config` answered with
/// `enabled: true`; a 404 (the route group is off), `enabled: false` or any error leaves it null and every chat entry
/// hides.
class ChatAvailability {
  const ChatAvailability({this.config, this.checkedAt});
  final ChatConfig? config;
  final DateTime? checkedAt;

  bool get available => config?.enabled == true;
}

final chatAvailabilityProvider = NotifierProvider<ChatAvailabilityController, ChatAvailability>(ChatAvailabilityController.new);

class ChatAvailabilityController extends Notifier<ChatAvailability> {
  /// At start and on resume, at most this often.
  static const recheckAfter = Duration(minutes: 10);
  Future<void>? _inFlight;

  @override
  ChatAvailability build() => const ChatAvailability();

  /// Asks the server unless it answered less than [maxAge] ago (ten minutes: at start and on resume); [force] asks now
  /// (the chat screen wants the office hours as they are). Help asks with a minute, so its line isn't stale.
  Future<void> check({bool force = false, Duration maxAge = recheckAfter}) {
    final checked = state.checkedAt;
    if (!force && checked != null && DateTime.now().difference(checked) < maxAge) return Future.value();
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    ChatConfig? config;
    try {
      final answer = await ref.read(chatApiProvider).config();
      config = answer.enabled ? answer : null;
    } catch (_) {
      config = null;
    }
    if (ref.mounted) state = ChatAvailability(config: config, checkedAt: DateTime.now());
  }
}

/// The active chat and past ones, for the Help screen's entry (unread replies, "Open chat").
final chatOverviewProvider = FutureProvider.autoDispose<ChatOverview?>((ref) async {
  if (!ref.watch(chatAvailabilityProvider.select((state) => state.available))) return null;
  if (!canChat(ref.watch(sessionProvider.select((session) => session.role)))) return null;
  return ref.watch(chatApiProvider).conversations();
}, retry: (_, _) => null);

/// Checks for a chat when a customer or shop owner is signed in, and again on resume (at most every 10 minutes).
/// Put once at the root of the app (main.dart).
class ChatAvailabilityWatcher extends ConsumerStatefulWidget {
  const ChatAvailabilityWatcher({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<ChatAvailabilityWatcher> createState() => _ChatAvailabilityWatcherState();
}

class _ChatAvailabilityWatcherState extends ConsumerState<ChatAvailabilityWatcher> {
  AppLifecycleListener? _lifecycle;

  bool get _chatter {
    final session = ref.read(sessionProvider);
    return session.status == SessionStatus.signedIn && canChat(session.role);
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (mounted && _chatter) unawaited(ref.read(chatAvailabilityProvider.notifier).check());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _chatter) unawaited(ref.read(chatAvailabilityProvider.notifier).check());
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      final signedInNow = next.status == SessionStatus.signedIn && (previous?.status != SessionStatus.signedIn || previous?.role != next.role);
      if (signedInNow && canChat(next.role)) unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
    });
    return widget.child;
  }
}
