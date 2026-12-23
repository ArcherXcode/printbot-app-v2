import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/features/chat/chat_api.dart';
import 'package:printbot/features/chat/chat_connection.dart';
import 'package:printbot/features/chat/chat_models.dart';

/// Shared by the live chat tests: a WebSocket server that answers as told, the HTTP side of the fallback, and the
/// objects the API sends (nestPrintbotBackend docs/live-chat.md). Nothing leaves the test.

const convId = 'c0000000-0000-4000-8000-000000000001';
const otherConvId = 'c0000000-0000-4000-8000-000000000002';

String iso(DateTime time) => time.toUtc().toIso8601String();

Map<String, Object?> conversationJson({
  String id = convId,
  String status = 'open',
  String source = 'chat',
  String? topic = 'payment',
  int lastSeq = 0,
  int userRead = 0,
  int staffRead = 0,
  int unread = 0,
  String? assigned,
  String? ticketId,
  bool canReply = true,
  String? lastMessage,
  DateTime? at,
}) {
  final time = iso(at ?? DateTime.now());
  return {
    'id': id,
    'status': status,
    'source': source,
    'topic': topic,
    'order_id': null,
    'created_at': time,
    'updated_at': time,
    'last_message_at': time,
    'resolved_at': status == 'resolved' ? time : null,
    'last_seq': lastSeq,
    'user_last_read_seq': userRead,
    'staff_last_read_seq': staffRead,
    'unread': unread,
    'assigned_name': assigned,
    'ticket_id': ticketId,
    'can_reply': canReply,
    'last_message': ?lastMessage,
  };
}

Map<String, Object?> messageJson(
  int seq, {
  String conversation = convId,
  String sender = 'user',
  String body = 'Hello',
  String? author,
  String kind = 'text',
  String? event,
  String? clientId,
  String? ticketId,
  DateTime? at,
}) =>
    {
      'id': 'm-$conversation-$seq',
      'conversation_id': conversation,
      'seq': seq,
      'sender': sender,
      'author_name': author,
      'kind': kind,
      'event': event,
      'body': body,
      'ticket_id': ticketId,
      'client_id': clientId,
      'created_at': iso(at ?? DateTime.now()),
    };

ChatConversation conversation({int lastSeq = 0, String status = 'open', int staffRead = 0, int userRead = 0, String? assigned}) =>
    ChatConversation.fromJson(conversationJson(lastSeq: lastSeq, status: status, staffRead: staffRead, userRead: userRead, assigned: assigned));

ChatMessage message(int seq, {String sender = 'user', String body = 'Hello', String? clientId, String conversation = convId, String? author}) =>
    ChatMessage.fromJson(messageJson(seq, sender: sender, body: body, clientId: clientId, conversation: conversation, author: author));

Map<String, Object?> configJson({bool enabled = true, bool openNow = true, bool staffOnline = true, String? opensAt}) => {
      'enabled': enabled,
      'open_now': openNow,
      'staff_online': staffOnline,
      'timezone': 'Asia/Kolkata',
      'hours': [
        for (final (day, label) in [('mon', 'Monday'), ('tue', 'Tuesday'), ('wed', 'Wednesday'), ('thu', 'Thursday'), ('fri', 'Friday'), ('sat', 'Saturday')])
          {'day': day, 'label': label, 'open': '09:00', 'close': '19:00'},
        {'day': 'sun', 'label': 'Sunday', 'open': null, 'close': null},
      ],
      'closed_dates': ['2026-12-25'],
      'opens_at': opensAt,
      'closes_at': null,
      'max_length': 2000,
      'max_lines': 60,
      'topics': [
        {'value': 'order', 'label': 'An order'},
        {'value': 'payment', 'label': 'A payment or refund'},
        {'value': 'printing', 'label': 'Printing or print quality'},
        {'value': 'account', 'label': 'My account'},
        {'value': 'shop', 'label': 'My shop', 'shops_only': true},
        {'value': 'other', 'label': 'Something else'},
      ],
      'ws_path': '/v1/api/chat/ws',
      'poll_wait_max': 25,
    };

/// One socket the fake server accepted: what the app sent ([sent], decoded) and the server's side ([push], [drop]).
class FakeSocket implements ChatSocket {
  final _frames = StreamController<dynamic>();
  final sent = <Map<String, dynamic>>[];
  int? _closeCode;
  bool closedByApp = false;
  int? appCloseCode;

  @override
  Stream<dynamic> get frames => _frames.stream;

  @override
  void send(String text) {
    if (_frames.isClosed) throw StateError('closed');
    sent.add((jsonDecode(text) as Map).cast<String, dynamic>());
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closedByApp = true;
    appCloseCode = code;
    _closeCode ??= code;
    if (!_frames.isClosed) await _frames.close();
  }

  @override
  int? get closeCode => _closeCode;

  bool get open => !_frames.isClosed;

  /// A frame from the server.
  void push(Map<String, Object?> frame) => _frames.add(jsonEncode(frame));

  /// The server closes with [code] (null: the connection drops without a close frame).
  void drop([int? code]) {
    _closeCode = code;
    if (!_frames.isClosed) _frames.close();
  }

  /// `ready` with an optional active conversation.
  void ready({Map<String, Object?>? active, bool openNow = true, bool staffOnline = true, Map<String, Object?>? blocked}) => push({
        'type': 'ready',
        'user_id': 'u1',
        'active': active,
        'open_now': openNow,
        'staff_online': staffOnline,
        'blocked': blocked,
        'server_time': iso(DateTime.now()),
      });

  List<Map<String, dynamic>> framesOf(String type) => [for (final frame in sent) if (frame['type'] == type) frame];
}

/// The server's socket endpoint: every connect makes a [FakeSocket], or fails while [refuse] is set.
class FakeChatServer {
  final sockets = <FakeSocket>[];
  final uris = <Uri>[];
  bool refuse = false;
  int attempts = 0;

  Future<ChatSocket> connect(Uri uri) async {
    attempts++;
    uris.add(uri);
    if (refuse) throw const ApiError(code: 'NETWORK_ERROR', message: 'refused');
    final socket = FakeSocket();
    sockets.add(socket);
    return socket;
  }

  FakeSocket get last => sockets.last;
}

/// The HTTP side the connection uses in the fallback and to catch up; every call is recorded.
class FakeChatHttp implements ChatHttp {
  final calls = <String>[];
  final polls = <Completer<ChatPollResult>>[];
  Object? postError;
  int nextSeq = 10;

  @override
  Future<ChatPage> conversation(String conversationId, {int? limit, int? beforeSeq, int? afterSeq}) async {
    calls.add('conversation $conversationId after=$afterSeq before=$beforeSeq');
    return ChatPage(conversation: ChatConversation.fromJson(conversationJson(id: conversationId)), messages: const []);
  }

  @override
  Future<ChatConversation?> markRead(String conversationId, int seq) async {
    calls.add('read $conversationId $seq');
    return null;
  }

  @override
  Future<({ChatConversation? conversation, ChatMessage message})> postMessage(String conversationId, String body, String clientId) async {
    calls.add('post $conversationId $clientId');
    if (postError != null) throw postError!;
    return (message: ChatMessage.fromJson(messageJson(nextSeq++, body: body, clientId: clientId, conversation: conversationId)), conversation: null);
  }

  @override
  Future<ChatPollResult> poll(String conversationId, int afterSeq, {int wait = 25, CancelToken? cancel}) {
    calls.add('poll $conversationId after=$afterSeq wait=$wait');
    final completer = Completer<ChatPollResult>();
    polls.add(completer);
    cancel?.whenCancel.then((_) {
      if (!completer.isCompleted) completer.completeError(const ApiError(code: 'ABORTED', message: 'cancelled'));
    });
    return completer.future;
  }

  @override
  Future<void> typing(String conversationId) async => calls.add('typing $conversationId');
}

/// Records what the connection tells its listener; [cursor] is what it answers for `sync` and the poll.
class RecordingListener implements ChatConnectionListener {
  ChatCursor? cursor;
  final statuses = <ChatLinkStatus>[];
  final events = <String>[];
  int signedOut = 0;

  @override
  ChatCursor? chatCursor() => cursor;

  @override
  void onChatStatus(ChatLinkStatus status) => statuses.add(status);

  @override
  void onChatReady(ChatReady ready) => events.add('ready');

  @override
  void onChatAck(String clientId, ChatMessage message, ChatConversation? conversation) => events.add('ack $clientId ${message.seq}');

  @override
  void onChatMessage(ChatMessage message, ChatConversation? conversation) => events.add('message ${message.seq}');

  @override
  void onChatMessages(ChatConversation? conversation, List<ChatMessage> messages) => events.add('messages ${messages.map((m) => m.seq).join(',')}');

  @override
  void onChatConversation(ChatConversation conversation) => events.add('conversation ${conversation.status}');

  @override
  void onChatTyping(String conversationId, String? name) => events.add('typing $name');

  @override
  void onChatRead(String conversationId, String by, int seq) => events.add('read $by $seq');

  @override
  void onChatBlocked(String? until) => events.add('blocked $until');

  @override
  void onChatUnblocked() => events.add('unblocked');

  @override
  void onChatFrameError(ChatFrameError error) => events.add('error ${error.code} ${error.clientId} ${error.retryAfter}');

  @override
  void onChatSignedOut() => signedOut++;
}
