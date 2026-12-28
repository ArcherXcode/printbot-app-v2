import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/offline/cache_policy.dart';
import '../../core/offline/network_status.dart';
import '../../core/offline/offline_store.dart';
import 'chat_api.dart';
import 'chat_models.dart';
import 'chat_session.dart' show ChatHistoryCache, SavedChat;
import 'chat_thread.dart' show PendingMessage;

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
    final store = ref.read(offlineStoreProvider);
    ChatConfig? config;
    var saved = false;
    try {
      final json = await ref.read(chatApiProvider).configJson();
      final answer = ChatConfig.fromJson(json);
      config = answer.enabled ? answer : null;
      unawaited(config != null ? store.write(chatConfigSlot, json) : store.remove(chatConfigSlot));
    } catch (error) {
      config = null;
      // Offline: the last configuration seen, so the saved copy of the active chat can still be read.
      if (error is ApiError && error.isOffline) {
        final copy = await store.read(chatConfigSlot);
        if (copy != null) {
          final answer = ChatConfig.fromJson(asJson(copy.json));
          config = answer.enabled ? answer : null;
          saved = config != null;
        }
      }
    }
    // A saved configuration is asked for again at the next chance (back online, resume).
    if (ref.mounted) state = ChatAvailability(config: config, checkedAt: saved ? null : DateTime.now());
  }
}

const chatConfigSlot = CacheSlot(CacheKind.chatConfig, 'config');
const chatHistorySlot = CacheSlot(CacheKind.chat, 'active');

/// The phone's saved copy of the active chat (docs/offline.md): the conversation and its latest messages.
class StoredChatHistory implements ChatHistoryCache {
  StoredChatHistory(this.store);
  final OfflineStore store;

  /// The newest messages kept.
  static const keep = 100;

  @override
  Future<SavedChat?> read() async {
    final saved = await store.read(chatHistorySlot);
    final json = asJson(saved?.json);
    final conversation = ChatConversation.tryParse(json['conversation']);
    if (saved == null || conversation == null) return null;
    return SavedChat(conversation: conversation, messages: ChatMessage.listFrom(json['messages']), savedAt: saved.savedAt, pending: PendingMessage.listFrom(json['pending']));
  }

  @override
  Future<void> write(ChatConversation conversation, List<ChatMessage> messages, List<PendingMessage> pending) => store.write(chatHistorySlot, {
        'conversation': conversation.toJson(),
        'messages': [for (final message in messages.length > keep ? messages.sublist(messages.length - keep) : messages) message.toJson()],
        if (pending.isNotEmpty) 'pending': [for (final item in pending) item.toJson()],
      });

  @override
  Future<void> clear() => store.remove(chatHistorySlot);
}

/// The active chat and past ones, for the Help screen's way back to it (unread replies, "Open chat").
/// Offline, the saved copy's conversation stands in for the active one.
final chatOverviewProvider = FutureProvider.autoDispose<ChatOverview?>((ref) async {
  if (!ref.watch(chatAvailabilityProvider.select((state) => state.available))) return null;
  if (!canChat(ref.watch(sessionProvider.select((session) => session.role)))) return null;
  final api = ref.watch(chatApiProvider);
  ref.listen(networkStatusProvider.select((network) => network.online), (was, online) {
    if (was == false && online) ref.invalidateSelf();
  });
  try {
    return await api.conversations();
  } on ApiError catch (error) {
    if (!error.isOffline) rethrow;
    final saved = await StoredChatHistory(ref.read(offlineStoreProvider)).read();
    if (saved == null || saved.conversation.resolved) rethrow;
    return ChatOverview(items: [saved.conversation], active: saved.conversation);
  }
}, retry: (_, _) => null);

/// The chat as one support request's page shows it: whether it can start from there, and the account's active chat.
final ticketChatProvider = FutureProvider.autoDispose.family<ChatOverview?, String>((ref, ticketId) async {
  if (!ref.watch(chatAvailabilityProvider.select((state) => state.available))) return null;
  if (!canChat(ref.watch(sessionProvider.select((session) => session.role)))) return null;
  return ref.watch(chatApiProvider).conversations(limit: 1, ticketId: ticketId);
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
    // Back online: the real configuration (offline, the saved one may be in use).
    ref.listen(networkStatusProvider.select((network) => network.online), (was, online) {
      if (was == false && online && _chatter) unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
    });
    ref.listen(sessionProvider, (previous, next) {
      final signedInNow = next.status == SessionStatus.signedIn && (previous?.status != SessionStatus.signedIn || previous?.role != next.role);
      if (signedInNow && canChat(next.role)) unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
    });
    return widget.child;
  }
}
