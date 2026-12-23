import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart' show CancelToken;

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import 'chat_api.dart';
import 'chat_models.dart';

/// The live channel to PrintBot support (nestPrintbotBackend docs/live-chat.md, "The WebSocket" and "The contract for
/// the Flutter app" 4–8), as the web app does it (reactPrintbotDashboard src/modules/chat/connection.ts):
///
/// - one socket; the access token only in the first frame (`auth`, never in the URL), a fresh one after every refresh
///   and on `token_expiring`;
/// - after `ready` (and on `resync`) a `sync` from the newest message we have;
/// - close codes: `4401` refresh the token and reconnect (a refused refresh signs out), `4403` stop (this account may
///   not chat), `4429` wait 30 s, `1012` reconnect now, anything else back off 1, 2, 4, 8, 16, 30 s with jitter (reset
///   once a socket stayed open 30 s);
/// - three connects in a row that never reached `ready`: the HTTP fallback (send + long poll) until the next resume;
/// - [pause] closes everything (the app went to the background a minute ago), [resume] reconnects and catches up.
enum ChatLinkStatus {
  /// The first connect.
  connecting,
  open,

  /// Lost the socket, trying again.
  reconnecting,

  /// Working over HTTP (send + poll).
  fallback,

  /// Closed while the app is in the background.
  paused,

  /// Stopped for good: signed out, this account may not chat, or the screen closed.
  stopped,
}

/// A text WebSocket (dart:io's, or a fake in tests).
abstract interface class ChatSocket {
  /// Incoming frames; done when the socket closes.
  Stream<dynamic> get frames;
  void send(String text);
  Future<void> close([int? code, String? reason]);

  /// The close code once [frames] is done (null: no close frame, a dropped connection).
  int? get closeCode;
}

typedef ChatSocketConnector = Future<ChatSocket> Function(Uri uri);

/// dart:io's WebSocket. Apps send no `Origin` (the server allows that: the token grants access).
class IoChatSocket implements ChatSocket {
  IoChatSocket._(this._socket);
  final WebSocket _socket;

  static Future<ChatSocket> connect(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final pending = WebSocket.connect(uri.toString(), customClient: client);
    try {
      final socket = await pending.timeout(const Duration(seconds: 15));
      // The server pings every 25 s too; ours finds a dead connection when nothing comes in.
      socket.pingInterval = const Duration(seconds: 30);
      return IoChatSocket._(socket);
    } on TimeoutException {
      // The handshake may still finish later: close what it brings.
      pending.then((socket) => socket.close(1000), onError: (Object _) {}).ignore();
      rethrow;
    }
  }

  @override
  Stream<dynamic> get frames => _socket;

  @override
  void send(String text) => _socket.add(text);

  @override
  Future<void> close([int? code, String? reason]) => _socket.close(code, reason);

  @override
  int? get closeCode => _socket.closeCode;
}

/// `ready`: the socket is signed in.
class ChatReady {
  const ChatReady({this.active, this.openNow, this.staffOnline, this.blocked});
  final ChatConversation? active;
  final bool? openNow, staffOnline;
  final ChatBlock? blocked;
}

/// A frame the server refused (the socket stays open), or a send over HTTP that failed in the fallback. [code] is the
/// server's (`CHAT_RATE_LIMITED`, `CHAT_RESOLVED`, `CHAT_BLOCKED`, `BAD_REQUEST`, …) or the app's transport code
/// (`NETWORK_ERROR`, `TIMEOUT`).
class ChatFrameError {
  const ChatFrameError({required this.code, required this.message, this.clientId, this.retryAfter});
  final String code, message;
  final String? clientId;
  final int? retryAfter;

  /// The message never reached the server (sending it again is safe and may work).
  bool get transport => const {'NETWORK_ERROR', 'TIMEOUT', 'ABORTED', 'UNKNOWN'}.contains(code) || code.startsWith('HTTP_5');
}

/// The conversation on screen and where to continue from.
typedef ChatCursor = ({String conversationId, int afterSeq});

/// What the connection tells the screen's state.
abstract interface class ChatConnectionListener {
  /// The conversation on screen and the newest `seq` we have (for `sync` and the poll); null when nothing is followed.
  ChatCursor? chatCursor();
  void onChatStatus(ChatLinkStatus status);
  void onChatReady(ChatReady ready);
  void onChatMessage(ChatMessage message, ChatConversation? conversation);
  void onChatAck(String clientId, ChatMessage message, ChatConversation? conversation);

  /// A `sync` answer or a poll result.
  void onChatMessages(ChatConversation? conversation, List<ChatMessage> messages);
  void onChatConversation(ChatConversation conversation);
  void onChatTyping(String conversationId, String? name);
  void onChatRead(String conversationId, String by, int seq);
  void onChatBlocked(String? until);
  void onChatUnblocked();
  void onChatFrameError(ChatFrameError error);

  /// The refresh token was refused: the session is over (the app's session already signed out).
  void onChatSignedOut();
}

class ChatConnection {
  ChatConnection({
    required this.listener,
    required this.http,
    required this.uri,
    required this.token,
    required this.refresh,
    ChatSocketConnector? connector,
    double Function()? random,
  })  : connector = connector ?? IoChatSocket.connect,
        _random = random ?? math.Random().nextDouble;

  final ChatConnectionListener listener;
  final ChatHttp http;

  /// The socket's address (from the config's `ws_path`).
  final Uri Function() uri;

  /// The access token to send, fresh enough to use (refreshed first when it is about to run out); null when signed out.
  final Future<String?> Function() token;

  /// Exchanges the refresh cookie for a new access token (throws [ApiError]; 401/403 means the session is over).
  final Future<void> Function() refresh;
  final ChatSocketConnector connector;
  final double Function() _random;

  /// Seconds between attempts (contract: 1, 2, 4, 8, 16, 30 with jitter).
  static const backoffSeconds = [1, 2, 4, 8, 16, 30];

  /// A socket open this long resets the backoff.
  static const stableAfter = Duration(seconds: 30);

  /// Connects in a row that never reached `ready` before switching to HTTP.
  static const fallbackAfter = 3;

  /// `4429`: too many sockets or frames.
  static const tooManyWait = Duration(seconds: 30);

  /// No `ready` this long after connecting counts as a failed connect (the server closes at 10 s without `auth`).
  static const readyTimeout = Duration(seconds: 15);
  static const pollWaitSeconds = 25;

  ChatSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  bool _ready = false, _everOpen = false, _stopped = true, _paused = false, _fallback = false, _polling = false;
  int _failures = 0, _attempt = 0, _epoch = 0;
  Timer? _retry, _stable, _readyTimer;
  CancelToken? _pollCancel;
  Completer<void>? _wake;
  ChatLinkStatus _status = ChatLinkStatus.stopped;

  ChatLinkStatus get status => _status;

  /// Frames and sends go out now (socket ready, or the HTTP fallback).
  bool get live => !_stopped && !_paused && (_fallback || _ready);
  bool get usingFallback => _fallback;

  /// Connects in a row that failed before `ready` (for tests and the debug log).
  int get failures => _failures;

  /// How many backoff steps were used since the last stable socket.
  int get attempt => _attempt;

  void start() {
    if (!_stopped) return;
    _stopped = false;
    _paused = false;
    _connect();
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _teardown();
    _setStatus(ChatLinkStatus.stopped);
  }

  /// The app has been in the background for a minute: close the socket (replies then come as push notifications).
  void pause() {
    if (_stopped || _paused) return;
    _paused = true;
    _teardown();
    _setStatus(ChatLinkStatus.paused);
  }

  /// The app is in front again: reconnect (the socket first, even after the fallback) and catch up; a socket that is
  /// still open just catches up.
  void resume() {
    if (_stopped) return;
    final wasPaused = _paused;
    _paused = false;
    if (!wasPaused && !_fallback && _ready) {
      syncCursor();
      return;
    }
    _teardown();
    _fallback = false;
    _failures = 0;
    _attempt = 0;
    _connect();
  }

  /// Sends a message: over the socket, or over HTTP in the fallback. False when it has to wait for a reconnect (the
  /// caller keeps it and sends it again after `ready`).
  bool send(String conversationId, String body, String clientId) {
    if (_stopped || _paused) return false;
    if (_fallback) {
      http.postMessage(conversationId, body, clientId).then(
        (result) => listener.onChatAck(clientId, result.message, result.conversation),
        onError: (Object error) => listener.onChatFrameError(_errorOf(error, clientId)),
      );
      return true;
    }
    return _frame({'type': 'send', 'conversation_id': conversationId, 'body': body, 'client_id': clientId});
  }

  void typing(String conversationId) {
    if (_stopped || _paused) return;
    if (_fallback) {
      http.typing(conversationId).catchError((Object _) {});
      return;
    }
    _frame({'type': 'typing', 'conversation_id': conversationId});
  }

  /// Marks read up to [seq]; false when it couldn't go out now.
  bool read(String conversationId, int seq) {
    if (_stopped || _paused) return false;
    if (_fallback) {
      http.markRead(conversationId, seq).then((conversation) {
        if (conversation != null) listener.onChatConversation(conversation);
      }, onError: (Object _) {});
      return true;
    }
    return _frame({'type': 'read', 'conversation_id': conversationId, 'seq': seq});
  }

  /// Asks for the messages after [afterSeq] (answered through [ChatConnectionListener.onChatMessages]).
  void sync(String conversationId, int afterSeq) {
    if (_stopped || _paused) return;
    if (_fallback) {
      http.conversation(conversationId, afterSeq: afterSeq, limit: 100).then(
        (page) => listener.onChatMessages(page.conversation, page.messages),
        onError: (Object _) {},
      );
      return;
    }
    _frame({'type': 'sync', 'conversation_id': conversationId, 'after_seq': afterSeq});
  }

  /// `sync` the conversation on screen from where we are.
  void syncCursor() {
    final cursor = listener.chatCursor();
    if (cursor != null) sync(cursor.conversationId, cursor.afterSeq);
  }

  /// The conversation on screen changed: the poll starts again for it (fallback only).
  void nudge() {
    if (!_fallback) return;
    _pollCancel?.cancel();
    _wakeUp();
  }

  // ---- the socket ----

  bool _frame(Map<String, Object?> frame) {
    final socket = _socket;
    if (socket == null || !_ready) return false;
    try {
      socket.send(jsonEncode(frame));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _setStatus(ChatLinkStatus status) {
    if (_status == status) return;
    _status = status;
    listener.onChatStatus(status);
  }

  void _cancelTimers() {
    _retry?.cancel();
    _stable?.cancel();
    _readyTimer?.cancel();
    _retry = _stable = _readyTimer = null;
  }

  /// Closes the socket and the poll, and makes every attempt in flight forget its result.
  void _teardown() {
    _epoch++;
    _cancelTimers();
    final socket = _socket;
    _socket = null;
    _ready = false;
    _subscription?.cancel();
    _subscription = null;
    socket?.close(1000, 'closed').catchError((Object _) {});
    _pollCancel?.cancel();
    _wakeUp();
  }

  void _schedule(Duration delay) {
    if (_stopped || _paused) return;
    _retry?.cancel();
    _retry = Timer(delay, () {
      _retry = null;
      _connect();
    });
  }

  /// The next backoff step, ±25 % so many phones don't come back at the same instant.
  Duration _backoff() {
    final base = backoffSeconds[math.min(_attempt, backoffSeconds.length - 1)];
    _attempt++;
    return Duration(milliseconds: (base * 1000 * (0.75 + _random() * 0.5)).round());
  }

  Future<void> _connect() async {
    if (_stopped || _paused) return;
    if (_fallback) {
      _poll();
      return;
    }
    final epoch = ++_epoch;
    _setStatus(_everOpen ? ChatLinkStatus.reconnecting : ChatLinkStatus.connecting);
    String? accessToken;
    try {
      accessToken = await token();
    } catch (error) {
      if (epoch != _epoch) return;
      if (error is ApiError && error.isAuthFailure) {
        _signedOut();
      } else {
        _schedule(_backoff());
      }
      return;
    }
    if (epoch != _epoch || _stopped || _paused) return;
    if (accessToken == null || accessToken.isEmpty) {
      _signedOut();
      return;
    }
    final ChatSocket socket;
    try {
      socket = await connector(uri());
    } catch (_) {
      if (epoch == _epoch) _afterClose(1006, wasReady: false);
      return;
    }
    if (epoch != _epoch || _stopped || _paused) {
      socket.close(1000, 'closed').catchError((Object _) {});
      return;
    }
    _socket = socket;
    _ready = false;
    _subscription = socket.frames.listen(
      (data) {
        if (identical(socket, _socket) && data is String) _onFrame(data);
      },
      onDone: () {
        if (!identical(socket, _socket)) return;
        final wasReady = _ready;
        _socket = null;
        _subscription = null;
        _ready = false;
        _cancelTimers();
        _afterClose(socket.closeCode ?? 1006, wasReady: wasReady);
      },
      onError: (Object _) {},
      cancelOnError: false,
    );
    try {
      socket.send(jsonEncode({'type': 'auth', 'token': accessToken}));
    } catch (_) {
      // The close that follows is handled by onDone.
    }
    _readyTimer = Timer(readyTimeout, () {
      if (!identical(socket, _socket) || _ready) return;
      _socket = null;
      _subscription?.cancel();
      _subscription = null;
      socket.close(1000, 'no ready').catchError((Object _) {});
      _afterClose(1006, wasReady: false);
    });
  }

  void _afterClose(int code, {required bool wasReady}) {
    if (_stopped || _paused) return;
    if (code == 4403) {
      // This account may not chat (an admin token): don't try again.
      stop();
      return;
    }
    if (!wasReady) {
      _failures++;
      if (_failures >= fallbackAfter) {
        _fallback = true;
        _poll();
        return;
      }
    }
    _setStatus(ChatLinkStatus.reconnecting);
    if (code == 4401) {
      // Sign-in needed: a fresh token, then at once.
      final epoch = _epoch;
      refresh().then((_) {
        if (epoch == _epoch) _schedule(Duration.zero);
      }, onError: (Object error) {
        if (epoch != _epoch) return;
        if (error is ApiError && error.isAuthFailure) {
          _signedOut();
        } else {
          _schedule(_backoff());
        }
      });
      return;
    }
    if (code == 4429) {
      _schedule(tooManyWait);
    } else if (code == 1012) {
      // The server is restarting: the next process takes it at once.
      _schedule(Duration.zero);
    } else {
      _schedule(_backoff());
    }
  }

  void _signedOut() {
    stop();
    listener.onChatSignedOut();
  }

  Future<void> _sendAuth() async {
    final epoch = _epoch;
    final accessToken = await token();
    final socket = _socket;
    if (epoch != _epoch || socket == null || accessToken == null) return;
    try {
      socket.send(jsonEncode({'type': 'auth', 'token': accessToken}));
    } catch (_) {}
  }

  void _onFrame(String raw) {
    final Json frame;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map) return;
      frame = parsed.cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final conversation = ChatConversation.tryParse(frame['conversation']);
    switch (frame['type']) {
      case 'ready':
        _ready = true;
        _everOpen = true;
        _failures = 0;
        _readyTimer?.cancel();
        _readyTimer = null;
        _setStatus(ChatLinkStatus.open);
        _stable?.cancel();
        _stable = Timer(stableAfter, () {
          _attempt = 0;
          _stable = null;
        });
        listener.onChatReady(ChatReady(
          active: ChatConversation.tryParse(frame['active']),
          openNow: frame['open_now'] is bool ? frame['open_now'] as bool : null,
          staffOnline: frame['staff_online'] is bool ? frame['staff_online'] as bool : null,
          blocked: ChatBlock.tryParse(frame['blocked']),
        ));
        syncCursor();
      case 'token_expiring':
        final epoch = _epoch;
        refresh().then((_) {
          if (epoch == _epoch) _sendAuth();
        }, onError: (Object error) {
          if (epoch == _epoch && error is ApiError && error.isAuthFailure) _signedOut();
        });
      case 'ack':
        final message = ChatMessage.tryParse(frame['message']);
        final clientId = asString(frame['client_id']);
        if (clientId != null && message != null) listener.onChatAck(clientId, message, conversation);
      case 'message':
        final message = ChatMessage.tryParse(frame['message']);
        if (message != null) listener.onChatMessage(message, conversation);
      case 'messages':
        listener.onChatMessages(conversation, ChatMessage.listFrom(frame['messages']));
      case 'conversation':
        if (conversation != null) listener.onChatConversation(conversation);
      case 'typing':
        final id = asString(frame['conversation_id']);
        if (id != null) listener.onChatTyping(id, asString(frame['name']));
      case 'read':
        final id = asString(frame['conversation_id']);
        final seq = asInt(frame['seq']);
        final by = frame['by'];
        if (id != null && seq != null && (by == 'staff' || by == 'user')) listener.onChatRead(id, by as String, seq);
      case 'blocked':
        listener.onChatBlocked(asString(frame['until']));
      case 'unblocked':
        listener.onChatUnblocked();
      case 'resync':
        // The server may have missed events (its Redis connection came back): catch up from where we are.
        syncCursor();
      case 'error':
        listener.onChatFrameError(ChatFrameError(
          code: asString(frame['code']) ?? 'UNKNOWN',
          message: asString(frame['message']) ?? ApiError.fallbackMessage,
          clientId: asString(frame['client_id']),
          retryAfter: asInt(frame['retry_after']),
        ));
      default:
        // `pong`, and anything newer than this build.
        break;
    }
  }

  // ---- the HTTP fallback ----

  void _wakeUp() {
    final wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  /// Waits [delay], or less when [nudge] or a teardown wakes the loop.
  Future<void> _sleep(Duration delay) {
    final wake = _wake = Completer<void>();
    final timer = Timer(delay, () {
      if (!wake.isCompleted) wake.complete();
    });
    return wake.future.whenComplete(timer.cancel);
  }

  Future<void> _poll() async {
    _setStatus(ChatLinkStatus.fallback);
    if (_polling) return;
    _polling = true;
    var backoff = 0;
    try {
      while (!_stopped && !_paused && _fallback) {
        final cursor = listener.chatCursor();
        if (cursor == null) {
          // Nothing on screen to follow yet; a new chat nudges the loop.
          await _sleep(const Duration(seconds: 15));
          continue;
        }
        final cancel = _pollCancel = CancelToken();
        try {
          final result = await http.poll(cursor.conversationId, cursor.afterSeq, wait: pollWaitSeconds, cancel: cancel);
          if (_stopped || _paused || !_fallback || cancel.isCancelled) continue;
          backoff = 0;
          _setStatus(ChatLinkStatus.fallback);
          listener.onChatMessages(result.conversation, result.messages);
          if (result.typing) listener.onChatTyping(cursor.conversationId, result.typingName);
        } catch (error) {
          if (cancel.isCancelled || (error is ApiError && error.code == 'ABORTED')) continue;
          if (error is ApiError && error.isAuthFailure) {
            _signedOut();
            return;
          }
          backoff = backoff == 0 ? 2 : math.min(30, backoff * 2);
          await _sleep(Duration(seconds: backoff));
        } finally {
          if (identical(_pollCancel, cancel)) _pollCancel = null;
        }
      }
    } finally {
      _polling = false;
    }
  }

  static ChatFrameError _errorOf(Object error, String clientId) {
    final mapped = asApiError(error);
    return ChatFrameError(code: mapped.reason ?? mapped.code, message: mapped.message, clientId: clientId, retryAfter: mapped.retryAfterSeconds);
  }
}
