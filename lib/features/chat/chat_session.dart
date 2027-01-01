import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/api_error.dart';
import 'chat_api.dart';
import 'chat_connection.dart';
import 'chat_models.dart';
import 'chat_thread.dart';
import '../device/device_model.dart' show playNotificationSound;

/// What the chat screen shows: the conversation on screen ([auto]: the active one), the start or away form ([fresh]),
/// or a past chat opened from the list ([history], read-only).
enum ChatMode { auto, fresh, history }

/// The active chat as last seen, from the phone's saved copy.
class SavedChat {
  const SavedChat({required this.conversation, required this.messages, required this.savedAt, this.pending = const []});
  final ChatConversation conversation;
  final List<ChatMessage> messages;
  final DateTime savedAt;

  /// Written but not sent yet: they go out the next time the chat is open with a connection.
  final List<PendingMessage> pending;
}

/// Where the active chat's latest messages are kept (the offline store; nothing in tests unless they give one).
abstract interface class ChatHistoryCache {
  Future<SavedChat?> read();
  Future<void> write(ChatConversation conversation, List<ChatMessage> messages, List<PendingMessage> pending);
  Future<void> clear();
}

/// One chat screen's state (the web app's useChatSession): the conversation on screen and its messages, unsent
/// messages, typing and read receipts, a block, and the live connection, which is open only while the screen is.
/// The contract's rules live here: send with a `client_id`, `ack`/error, `CHAT_RATE_LIMITED` waits `retry_after`,
/// unsent messages go again after a reconnect with the same `client_id`, messages by `seq` (deduplicated, gaps
/// synced), "is typing" for 6 s, typing sent at most every 3 s, read receipts a second after PrintBot's newest message
/// shows, and the socket closed a minute after the app goes to the background.
class ChatSession extends ChangeNotifier implements ChatConnectionListener {
  ChatSession({
    required this.api,
    required ChatConfig config,
    required ChatConnection Function(ChatConnectionListener listener) connect,
    DateTime Function()? now,
    String Function()? newClientId,
    this.cache,
  })  : _now = now ?? DateTime.now,
        _newClientId = newClientId ?? (() => const Uuid().v4()) {
    _config = config;
    connection = connect(this);
  }

  final ChatApi api;

  /// The active chat's saved copy: written as it changes, shown when PrintBot can't be reached.
  final ChatHistoryCache? cache;
  late final ChatConnection connection;
  final DateTime Function() _now;
  final String Function() _newClientId;

  static const typingShownFor = Duration(seconds: 6);
  static const typingSendEvery = Duration(seconds: 3);
  static const readAfter = Duration(seconds: 1);

  /// No `ack` this long after a send while connected: "Not sent · Retry" (it is sent again after a reconnect).
  static const ackTimeout = Duration(seconds: 15);

  /// In the background this long: the socket closes.
  static const closeInBackground = Duration(minutes: 1);
  static const pageSize = 50;

  late ChatConfig _config;
  ChatConfig get config => _config;
  set config(ChatConfig value) {
    _config = value;
    _notify();
  }

  ChatOverview? overview;
  Object? overviewError;
  bool overviewLoading = false;

  ChatMode mode = ChatMode.auto;
  ChatConversation? current;
  final thread = ChatThread();
  String? typingName;
  ChatLinkStatus status = ChatLinkStatus.connecting;
  ChatBlock? blocked;
  bool loadingConversation = false, loadError = false, olderLoading = false, offlineSent = false;

  /// PrintBot's newest message that arrived live (not from a page), for screen readers to announce.
  ChatMessage? lastIncoming;

  /// The conversation on screen is the phone's saved copy, saved then (PrintBot couldn't be reached).
  DateTime? savedCopyAt;
  Timer? _saveTimer;

  /// The screen is the one in front and the app is in the foreground (read receipts only go out then).
  bool _visible = false;
  bool _disposed = false;
  bool _started = false;
  int _loadToken = 0;
  int? _syncRequestedAfter;
  DateTime? _lastTypingSent;
  Timer? _typingTimer, _readTimer, _backgroundTimer;
  final _ackTimers = <String, Timer>{};
  final _retryTimers = <String, Timer>{};

  List<ChatMessage> get messages => thread.messages;
  List<PendingMessage> get pending => List.unmodifiable(thread.pending);
  bool get hasOlder => thread.hasOlder;

  /// Writing is possible: a conversation that isn't resolved, the account isn't blocked, the server says it can reply.
  bool get canReply {
    final conversation = current;
    return conversation != null && conversation.canReply && !conversation.resolved && blocked == null;
  }

  /// An active chat other than the one on screen (a past one is open): starting again would write into it.
  ChatConversation? get activeElsewhere {
    final active = overview?.active;
    return active != null && active.id != current?.id && !active.resolved ? active : null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Opens the connection and loads the account's chats.
  void start() {
    if (_started) return;
    _started = true;
    connection.start();
    loadOverview();
  }

  @override
  void dispose() {
    _disposed = true;
    connection.stop();
    _typingTimer?.cancel();
    _readTimer?.cancel();
    _backgroundTimer?.cancel();
    _saveTimer?.cancel();
    for (final timer in [..._ackTimers.values, ..._retryTimers.values]) {
      timer.cancel();
    }
    super.dispose();
  }

  // ---- loading ----

  Future<void> loadOverview() async {
    overviewLoading = true;
    _notify();
    try {
      final next = await api.conversations();
      if (_disposed) return;
      overview = next;
      overviewError = null;
      blocked = next.blocked;
      savedCopyAt = null;
      // No active chat any more: its saved copy goes.
      if (next.active == null) unawaited(cache?.clear());
      if (mode == ChatMode.auto && current == null && next.active != null) adopt(next.active!);
    } catch (error) {
      if (_disposed) return;
      overviewError = error;
      if (error is ApiError && error.isOffline && mode == ChatMode.auto && current == null) await _showSaved();
    } finally {
      overviewLoading = false;
      _notify();
    }
  }

  /// Offline: the active chat as last saved, with its messages (new ones are sent once the connection is back).
  Future<void> _showSaved() async {
    final saved = await cache?.read();
    if (saved == null || _disposed || current != null) return;
    overview ??= ChatOverview(items: [saved.conversation], active: saved.conversation);
    overviewError = null;
    savedCopyAt = saved.savedAt;
    adopt(saved.conversation, initial: saved.messages);
    await _restorePending(saved.conversation.id, from: saved);
  }

  /// Keeps the active chat's latest messages on the phone (a second after the last change).
  void _save() {
    final store = cache;
    final conversation = current;
    if (store == null || conversation == null || mode != ChatMode.auto || savedCopyAt != null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () {
      _saveTimer = null;
      final shown = current;
      if (_disposed || shown == null || shown.id != conversation.id) return;
      unawaited(shown.resolved ? store.clear() : store.write(shown, thread.messages, List.of(thread.pending)));
    });
  }

  /// The unsent messages changed: kept at once (the screen may be left, or the app closed, the next moment).
  void _savePending() {
    final store = cache;
    final conversation = current;
    if (store == null || conversation == null || conversation.resolved || mode != ChatMode.auto) return;
    unawaited(store.write(conversation, thread.messages, List.of(thread.pending)));
  }

  /// Unsent messages from the last time this chat was open. The same `client_id` never sends one twice.
  Future<void> _restorePending(String conversationId, {SavedChat? from}) async {
    final saved = from ?? await cache?.read();
    if (saved == null || saved.pending.isEmpty || _disposed || current?.id != conversationId || current!.resolved) return;
    for (final item in saved.pending) {
      final sent = thread.messages.any((message) => message.clientId == item.clientId);
      if (!sent && thread.pendingFor(item.clientId) == null) thread.putPending(item);
    }
    _notify();
    if (connection.live) _sendWaiting();
  }

  /// The list behind the entry and "Earlier chats" (silently: a failure keeps what there is).
  void _refreshOverview() {
    api.conversations().then((next) {
      if (_disposed) return;
      overview = next;
      blocked = next.blocked;
      _notify();
    }, onError: (Object _) {});
  }

  /// Shows [conversation]: its newest messages from the API unless [initial] gives them.
  void adopt(ChatConversation conversation, {List<ChatMessage>? initial}) {
    final token = ++_loadToken;
    final opened = current?.id != conversation.id;
    if (opened) {
      thread.clear();
      _syncRequestedAfter = null;
    }
    current = conversation;
    // Read before anything of this chat is saved over it.
    if (opened && initial == null && mode == ChatMode.auto) unawaited(_restorePending(conversation.id));
    _clearTyping(notify: false);
    loadError = false;
    if (initial != null) {
      thread.add(conversation.id, initial);
      loadingConversation = false;
      connection.nudge();
      _afterChange();
      return;
    }
    loadingConversation = thread.isEmpty;
    _notify();
    api.conversation(conversation.id, limit: pageSize).then((page) {
      if (token != _loadToken || _disposed) return;
      final shown = current;
      current = shown != null && shown.id == page.conversation.id ? shown.mergedWith(page.conversation) : page.conversation;
      thread.add(page.conversation.id, page.messages);
      savedCopyAt = null;
      loadingConversation = false;
      connection.nudge();
      // Anything that arrived between this page and the socket's own sync.
      if (connection.live && !current!.resolved) connection.sync(page.conversation.id, thread.newestSeq);
      _afterChange();
    }, onError: (Object error) async {
      if (token != _loadToken || _disposed) return;
      // Offline: the saved messages of this conversation, when the phone has them.
      if (error is ApiError && error.isOffline && mode == ChatMode.auto && thread.isEmpty) {
        final saved = await cache?.read();
        if (token != _loadToken || _disposed) return;
        if (saved != null && saved.conversation.id == conversation.id) {
          thread.add(conversation.id, saved.messages);
          savedCopyAt = saved.savedAt;
          loadingConversation = false;
          _notify();
          return;
        }
      }
      loadingConversation = false;
      loadError = true;
      _notify();
    });
  }

  void reload() {
    final conversation = current;
    if (conversation != null) {
      adopt(conversation);
    } else {
      loadOverview();
    }
  }

  Future<void> loadOlder() async {
    final conversation = current;
    final oldest = thread.oldestSeq;
    if (conversation == null || oldest <= 1 || olderLoading) return;
    olderLoading = true;
    _notify();
    try {
      final page = await api.conversation(conversation.id, beforeSeq: oldest, limit: pageSize);
      if (current?.id == conversation.id) thread.add(conversation.id, page.messages);
    } catch (_) {
      // Scrolling up again tries again.
    } finally {
      olderLoading = false;
      _notify();
    }
  }

  // ---- after anything changed ----

  /// Asks for what's missing (a gap, or newer messages than we have), the read receipt, and redraws.
  void _afterChange() {
    _checkGaps();
    _scheduleRead();
    _save();
    _notify();
  }

  void _checkGaps() {
    final conversation = current;
    if (conversation == null || loadingConversation) return;
    final after = thread.missingAfter(conversation.lastSeq);
    if (after == null || after == _syncRequestedAfter) return;
    _syncRequestedAfter = after;
    connection.sync(conversation.id, after);
  }

  /// A second after PrintBot's newest message shows (screen in front, app in the foreground): `read`.
  void _scheduleRead() {
    _readTimer?.cancel();
    _readTimer = null;
    final conversation = current;
    if (!_visible || conversation == null || !connection.live) return;
    final newest = thread.newestFromSupport;
    if (newest <= conversation.userLastReadSeq) return;
    _readTimer = Timer(readAfter, () {
      _readTimer = null;
      final shown = current;
      if (_disposed || !_visible || shown == null || shown.id != conversation.id) return;
      if (connection.read(shown.id, newest)) {
        current = shown.copyWith(userLastReadSeq: math.max(shown.userLastReadSeq, newest), unread: 0);
        _notify();
      }
    });
  }

  /// The screen is in front with the app in the foreground (or not).
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    if (value) _scheduleRead();
  }

  bool get visible => _visible;

  // ---- the app's lifecycle ----

  /// The app went to the background: the socket closes a minute later.
  void appPaused() {
    visible = false;
    _backgroundTimer?.cancel();
    _backgroundTimer = Timer(closeInBackground, () {
      _backgroundTimer = null;
      connection.pause();
    });
  }

  /// The app is in front again: reconnect (or catch up on the open socket) and the list.
  void appResumed() {
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
    connection.resume();
    _refreshOverview();
  }

  // ---- sending ----

  /// Shows the message at once as "Sending" and sends it (now, or after the next `ready`).
  void send(String text) {
    final conversation = current;
    final body = text.trim();
    if (conversation == null || body.isEmpty || !canReply) return;
    final item = PendingMessage(clientId: _newClientId(), body: body, createdAt: _now());
    thread.putPending(item);
    _notify();
    _savePending();
    _dispatch(item);
  }

  void retry(String clientId) {
    final item = thread.pendingFor(clientId);
    if (item == null) return;
    final next = item.sending();
    thread.putPending(next);
    _notify();
    _dispatch(next);
  }

  void discard(String clientId) {
    _ackTimers.remove(clientId)?.cancel();
    _retryTimers.remove(clientId)?.cancel();
    thread.removePending(clientId);
    _notify();
    _savePending();
  }

  void _dispatch(PendingMessage item) {
    final conversation = current;
    if (conversation == null || conversation.resolved) return;
    _retryTimers.remove(item.clientId)?.cancel();
    if (!connection.send(conversation.id, item.body, item.clientId)) return;
    _ackTimers.remove(item.clientId)?.cancel();
    _ackTimers[item.clientId] = Timer(ackTimeout, () {
      _ackTimers.remove(item.clientId);
      final still = thread.pendingFor(item.clientId);
      if (still != null && !still.failed) _markFailed(item.clientId, null, retryable: true);
    });
  }

  /// Sends every message still waiting (and those lost with a connection) after a reconnect: same `client_id`, so
  /// none is stored twice.
  void _sendWaiting() {
    for (final item in List.of(thread.pending)) {
      if (!item.failed) {
        _dispatch(item);
      } else if (item.retryable) {
        final next = item.sending();
        thread.putPending(next);
        _dispatch(next);
      }
    }
  }

  void _markFailed(String clientId, String? error, {required bool retryable}) {
    _ackTimers.remove(clientId)?.cancel();
    final item = thread.pendingFor(clientId);
    if (item == null) return;
    thread.putPending(item.failedWith(error, retryable: retryable));
    _notify();
    _savePending();
  }

  /// Tells support the customer is typing (at most every 3 s).
  void typing() {
    final conversation = current;
    if (conversation == null || !canReply) return;
    final now = _now();
    final last = _lastTypingSent;
    if (last != null && now.difference(last) < typingSendEvery) return;
    _lastTypingSent = now;
    connection.typing(conversation.id);
  }

  // ---- starting and ending ----

  /// Starts a chat (or adds to the active one). Throws the API's error for the form (409 CHAT_CLOSED: the away form).
  Future<ChatStarted> startChat({required String message, required String? ticketId, String? topic}) async {
    final result = await api.start(message: message, ticketId: ticketId, topic: topic, clientId: _newClientId());
    mode = ChatMode.auto;
    offlineSent = false;
    adopt(result.conversation, initial: [?result.message]);
    _refreshOverview();
    return result;
  }

  /// The away form. Throws the API's error for the form.
  Future<ChatStarted> sendOffline({required String message, required String? ticketId, required String topic}) async {
    final result = await api.offline(message: message, ticketId: ticketId, topic: topic, clientId: _newClientId());
    mode = ChatMode.auto;
    offlineSent = true;
    adopt(result.conversation, initial: [?result.message]);
    _refreshOverview();
    return result;
  }

  /// The customer ends the chat. Throws the API's error.
  Future<void> end() async {
    final conversation = current;
    if (conversation == null) return;
    final result = await api.end(conversation.id);
    final shown = current;
    if (shown != null && shown.id == conversation.id) {
      current = result != null ? shown.mergedWith(result) : shown.copyWith(status: 'resolved');
    }
    _clearTyping(notify: false);
    _refreshOverview();
    _notify();
  }

  /// Leaves the conversation on screen for the start (or away) form.
  void startNew() {
    _loadToken++;
    mode = ChatMode.fresh;
    current = null;
    thread.clear();
    offlineSent = false;
    loadError = false;
    loadingConversation = false;
    _clearTyping(notify: false);
    _refreshOverview();
    _notify();
  }

  /// Opens a past (resolved) chat, read-only.
  void openPast(ChatConversation conversation) {
    mode = ChatMode.history;
    offlineSent = false;
    adopt(conversation);
  }

  // ---- typing from support ----

  void _clearTyping({bool notify = true}) {
    _typingTimer?.cancel();
    _typingTimer = null;
    if (typingName == null) return;
    typingName = null;
    if (notify) _notify();
  }

  // ---- ChatConnectionListener ----

  @override
  ChatCursor? chatCursor() {
    final conversation = current;
    if (conversation == null || conversation.resolved || thread.isEmpty) return null;
    return (conversationId: conversation.id, afterSeq: thread.missingAfter(conversation.lastSeq) ?? thread.newestSeq);
  }

  @override
  void onChatStatus(ChatLinkStatus value) {
    status = value;
    if (value == ChatLinkStatus.fallback) {
      _sendWaiting();
      _scheduleRead();
    }
    _notify();
  }

  @override
  void onChatReady(ChatReady ready) {
    blocked = ready.blocked;
    _syncRequestedAfter = null;
    // Connected: what is missing since the saved copy arrives through the sync; the copy is current again.
    savedCopyAt = null;
    if (ready.openNow != null || ready.staffOnline != null) {
      final c = _config;
      _config = ChatConfig(
        enabled: c.enabled,
        openNow: ready.openNow ?? c.openNow,
        staffOnline: ready.staffOnline ?? c.staffOnline,
        timezone: c.timezone,
        hours: c.hours,
        closedDates: c.closedDates,
        opensAt: c.opensAt,
        closesAt: c.closesAt,
        maxLength: c.maxLength,
        maxLines: c.maxLines,
        topics: c.topics,
        wsPath: c.wsPath,
        pollWaitMax: c.pollWaitMax,
      );
    }
    final active = ready.active;
    if (current == null && mode == ChatMode.auto && active != null && !active.resolved) adopt(active);
    _sendWaiting();
    _scheduleRead();
    _notify();
  }

  @override
  void onChatMessage(ChatMessage message, ChatConversation? conversation) {
    final shown = current;
    if (shown != null && message.conversationId == shown.id) {
      final added = thread.add(shown.id, [message]);
      if (conversation != null) current = shown.mergedWith(conversation);
      if (message.sender != 'user') {
        _clearTyping(notify: false);
        if (added) {
          lastIncoming = message;
          // The chat is open here, so no push comes for it.
          playNotificationSound().ignore();
        }
      }
      _afterChange();
    } else if (shown == null && mode == ChatMode.auto && conversation != null && !conversation.resolved) {
      adopt(conversation);
    } else {
      // Another conversation of this account (a past one is open): the list behind the entry changed.
      _refreshOverview();
    }
  }

  @override
  void onChatAck(String clientId, ChatMessage message, ChatConversation? conversation) {
    _ackTimers.remove(clientId)?.cancel();
    _retryTimers.remove(clientId)?.cancel();
    final shown = current;
    if (shown != null && message.conversationId == shown.id) {
      thread.add(shown.id, [message.clientId == null ? message.withClientId(clientId) : message]);
      if (conversation != null) current = shown.mergedWith(conversation);
    }
    thread.removePending(clientId);
    _savePending();
    _afterChange();
  }

  @override
  void onChatMessages(ChatConversation? conversation, List<ChatMessage> messages) {
    final shown = current;
    if (shown == null) return;
    if (conversation != null && conversation.id == shown.id) current = shown.mergedWith(conversation);
    thread.add(shown.id, messages);
    if (messages.any((message) => message.conversationId == shown.id && message.sender != 'user')) _clearTyping(notify: false);
    _afterChange();
  }

  @override
  void onChatConversation(ChatConversation conversation) {
    final shown = current;
    if (shown != null && shown.id == conversation.id) {
      current = shown.mergedWith(conversation);
      if (conversation.resolved) _clearTyping(notify: false);
      _afterChange();
    } else if (shown == null && mode == ChatMode.auto && !conversation.resolved) {
      adopt(conversation);
    }
    _refreshOverview();
  }

  @override
  void onChatTyping(String conversationId, String? name) {
    if (current?.id != conversationId) return;
    typingName = name != null && name.trim().isNotEmpty ? name.trim() : 'Support';
    _typingTimer?.cancel();
    _typingTimer = Timer(typingShownFor, () {
      _typingTimer = null;
      typingName = null;
      _notify();
    });
    _notify();
  }

  @override
  void onChatRead(String conversationId, String by, int seq) {
    final shown = current;
    if (shown == null || shown.id != conversationId) return;
    current = by == 'staff'
        ? shown.copyWith(staffLastReadSeq: math.max(shown.staffLastReadSeq, seq))
        : shown.copyWith(userLastReadSeq: math.max(shown.userLastReadSeq, seq));
    _notify();
  }

  @override
  void onChatBlocked(String? until) {
    blocked = ChatBlock(until: until);
    _refreshOverview();
    _notify();
  }

  @override
  void onChatUnblocked() {
    blocked = null;
    _refreshOverview();
    _notify();
  }

  @override
  void onChatFrameError(ChatFrameError error) {
    if (error.code == 'CHAT_BLOCKED') {
      blocked ??= const ChatBlock();
      _refreshOverview();
    }
    final clientId = error.clientId;
    if (clientId == null || thread.pendingFor(clientId) == null) {
      _notify();
      return;
    }
    switch (error.code) {
      case 'CHAT_RATE_LIMITED' || 'HTTP_429':
        // Too fast: it goes out again by itself once the server allows it (still "Sending").
        _ackTimers.remove(clientId)?.cancel();
        _retryTimers.remove(clientId)?.cancel();
        _retryTimers[clientId] = Timer(Duration(seconds: math.max(1, error.retryAfter ?? 5)), () {
          _retryTimers.remove(clientId);
          final item = thread.pendingFor(clientId);
          if (item != null && !item.failed) _dispatch(item);
        });
      case 'CHAT_RESOLVED':
        _markFailed(clientId, 'This chat has ended', retryable: false);
        final shown = current;
        if (shown != null) {
          api.conversation(shown.id, limit: 1).then((page) {
            if (current?.id == page.conversation.id) {
              current = current!.mergedWith(page.conversation);
              _notify();
            }
          }, onError: (Object _) {});
        }
      case 'CHAT_BLOCKED':
        _markFailed(clientId, 'Chat is paused for this account', retryable: false);
      default:
        if (error.transport) {
          _markFailed(clientId, null, retryable: true);
        } else {
          _markFailed(clientId, error.message, retryable: false);
        }
    }
    _notify();
  }

  @override
  void onChatSignedOut() {
    status = ChatLinkStatus.stopped;
    _notify();
  }
}

/// The API error's code that matters to the chat forms: the server's domain code (`CHAT_CLOSED`, `CHAT_BLOCKED`, …)
/// or the transport/HTTP code.
String chatErrorCode(Object error) {
  final mapped = asApiError(error);
  return mapped.reason ?? mapped.code;
}
