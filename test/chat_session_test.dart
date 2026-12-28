import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_client.dart';
import 'package:printbot/core/auth/token_store.dart';
import 'package:printbot/features/chat/chat_api.dart';
import 'package:printbot/features/chat/chat_connection.dart';
import 'package:printbot/features/chat/chat_models.dart';
import 'package:printbot/features/chat/chat_session.dart';
import 'package:printbot/features/chat/chat_thread.dart';

import 'support/chat_fakes.dart';
import 'support/sign_in_fakes.dart';

/// The chat screen's state without the screen (the web app's useChatSession): sending with a client id, acks and
/// errors, resending after a reconnect, rate limits, gaps, typing both ways, read receipts and the background close,
/// against a fake API (HTTP) and a fake socket server. Time is the test's fake clock.

class _Hooks implements SessionHooks {
  @override
  String? accessToken = 'tok';

  @override
  void onAccessToken(String token) => accessToken = token;

  @override
  void onSessionExpired() => accessToken = null;
}

class _Rig {
  _Rig({Map<String, Object?>? active, List<Map<String, Object?>>? page, ChatHistoryCache? cache}) {
    final activeJson = active ?? conversationJson(lastSeq: 2, userRead: 2);
    api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [activeJson], 'active': activeJson, 'blocked': null});
    api.routes['GET /chat/conversations/$convId'] = (_) => Reply.ok({
          'conversation': activeJson,
          'messages': page ?? [messageJson(1, body: 'My refund is late'), messageJson(2, sender: 'staff', author: 'Asha', body: 'Looking into it')],
        });
    final chatApi = ChatApi(ApiClient(tokens: TokenStore(), session: _Hooks(), adapter: api));
    session = ChatSession(
      api: chatApi,
      config: ChatConfig.fromJson(configJson()),
      connect: (listener) => ChatConnection(
        listener: listener,
        http: chatApi,
        uri: () => Uri.parse('ws://127.0.0.1:3100/v1/api/chat/ws'),
        token: () async => 'tok',
        refresh: () async {},
        connector: server.connect,
        random: () => 0.5,
      ),
      now: () => now,
      newClientId: () => 'client-${++ids}',
      cache: cache,
    );
  }

  final api = FakeApi();
  final server = FakeChatServer();
  late final ChatSession session;
  DateTime now = DateTime(2026, 12, 23, 12);
  int ids = 0;

  /// Starts the session, loads the active conversation and brings the socket to `ready`.
  Future<FakeSocket> open(WidgetTester tester) async {
    session.start();
    await settle(tester, 3);
    server.last.ready();
    await settle(tester, 2);
    return server.last;
  }
}

/// The phone's saved copy, outliving the screen.
class _Saved implements ChatHistoryCache {
  SavedChat? copy;

  @override
  Future<SavedChat?> read() async => copy;

  @override
  Future<void> write(ChatConversation conversation, List<ChatMessage> messages, List<PendingMessage> pending) async => copy = SavedChat(
        conversation: conversation,
        messages: messages,
        savedAt: DateTime(2026),
        pending: PendingMessage.listFrom([for (final item in pending) item.toJson()]),
      );

  @override
  Future<void> clear() async => copy = null;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('send: "Sending" at once with a client id, the stored message on ack, once even when the message frame comes too', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    expect(rig.session.messages.map((m) => m.seq), [1, 2]);
    rig.session.send('  Thanks!  ');
    expect(rig.session.pending.single.body, 'Thanks!');
    expect(rig.session.pending.single.failed, isFalse);
    expect(socket.framesOf('send').single, {'type': 'send', 'conversation_id': convId, 'body': 'Thanks!', 'client_id': 'client-1'});
    socket.push({'type': 'ack', 'client_id': 'client-1', 'message': messageJson(3, body: 'Thanks!', clientId: 'client-1'), 'conversation': conversationJson(lastSeq: 3)});
    socket.push({'type': 'message', 'message': messageJson(3, body: 'Thanks!', clientId: 'client-1'), 'conversation': conversationJson(lastSeq: 3)});
    await settle(tester, 1);
    expect(rig.session.pending, isEmpty);
    expect(rig.session.messages.map((m) => m.seq), [1, 2, 3]);
    expect(rig.session.messages.last.clientId, 'client-1');
    // The ack timer was cancelled: nothing turns into "Not sent" later.
    await tester.pump(const Duration(seconds: 20));
    expect(rig.session.pending, isEmpty);
    rig.session.dispose();
  });

  testWidgets('messages by seq whatever order they come in; a gap asks for a sync from the end of the unbroken run', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    socket.push({'type': 'message', 'message': messageJson(5, sender: 'staff', author: 'Asha', body: 'Five'), 'conversation': conversationJson(lastSeq: 5)});
    await settle(tester, 1);
    expect(socket.framesOf('sync').last, {'type': 'sync', 'conversation_id': convId, 'after_seq': 2});
    socket.push({'type': 'messages', 'conversation': conversationJson(lastSeq: 5), 'messages': [messageJson(4, sender: 'staff', body: 'Four'), messageJson(3, body: 'Three')]});
    await settle(tester, 1);
    expect(rig.session.messages.map((m) => m.seq), [1, 2, 3, 4, 5]);
    final syncs = socket.framesOf('sync').length;
    socket.push({'type': 'message', 'message': messageJson(4, sender: 'staff', body: 'Four'), 'conversation': conversationJson(lastSeq: 5)});
    await settle(tester, 1);
    expect(rig.session.messages, hasLength(5), reason: 'a repeated message is ignored');
    expect(socket.framesOf('sync'), hasLength(syncs), reason: 'no gap, no sync');
    rig.session.dispose();
  });

  testWidgets('unsent messages are kept while disconnected and sent again after the reconnect with the same client id', (tester) async {
    final rig = _Rig();
    final first = await rig.open(tester);
    first.drop(1006);
    await settle(tester, 1);
    expect(rig.session.status, ChatLinkStatus.reconnecting);
    rig.session.send('Are you there?');
    expect(rig.session.pending.single.failed, isFalse, reason: 'still "Sending" while it waits');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester, 1);
    final second = rig.server.last;
    expect(identical(second, first), isFalse);
    expect(second.framesOf('send'), isEmpty, reason: 'not before ready');
    second.ready();
    await settle(tester, 1);
    expect(second.framesOf('send').single['client_id'], 'client-1');
    rig.session.dispose();
  });

  testWidgets('a message written offline is sent when the chat is opened again, once', (tester) async {
    final saved = _Saved();
    final rig = _Rig(cache: saved);
    final socket = await rig.open(tester);
    socket.drop(1006);
    await settle(tester, 1);
    rig.session.send('Are you there?');
    await settle(tester, 1);
    // The screen is left before the connection is back.
    rig.session.dispose();
    expect(saved.copy!.pending.single.body, 'Are you there?');

    final again = _Rig(cache: saved);
    final next = await again.open(tester);
    expect(next.framesOf('send').single, {'type': 'send', 'conversation_id': convId, 'body': 'Are you there?', 'client_id': 'client-1'});
    next.push({'type': 'ack', 'client_id': 'client-1', 'message': messageJson(3, body: 'Are you there?', clientId: 'client-1'), 'conversation': conversationJson(lastSeq: 3)});
    await settle(tester, 1);
    expect(again.session.pending, isEmpty);
    expect(saved.copy!.pending, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    again.session.dispose();
  });

  testWidgets('no ack in 15 s: "Not sent"; it goes again with the same client id after the next ready', (tester) async {
    final rig = _Rig();
    final first = await rig.open(tester);
    rig.session.send('Hello?');
    await tester.pump(ChatSession.ackTimeout);
    expect(rig.session.pending.single.failed, isTrue);
    expect(rig.session.pending.single.error, isNull);
    first.drop(1001);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester, 1);
    rig.server.last.ready();
    await settle(tester, 1);
    expect(rig.server.last.framesOf('send').single['client_id'], 'client-1');
    expect(rig.session.pending.single.failed, isFalse);
    rig.session.dispose();
  });

  testWidgets('CHAT_RATE_LIMITED: waits retry_after, then sends again with the same client id (still "Sending")', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    rig.session.send('One more');
    socket.push({'type': 'error', 'code': 'CHAT_RATE_LIMITED', 'message': 'Too many messages. Please wait a moment.', 'client_id': 'client-1', 'retry_after': 3});
    await settle(tester, 1);
    expect(rig.session.pending.single.failed, isFalse);
    await tester.pump(const Duration(milliseconds: 2800));
    expect(socket.framesOf('send'), hasLength(1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(socket.framesOf('send').map((frame) => frame['client_id']), ['client-1', 'client-1']);
    rig.session.dispose();
  });

  testWidgets('CHAT_RESOLVED: "This chat has ended" and the chat reloads as ended; CHAT_BLOCKED: blocked; others: the server\'s words', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    rig.api.routes['GET /chat/conversations/$convId'] = (_) => Reply.ok({'conversation': conversationJson(lastSeq: 2, status: 'resolved', canReply: false), 'messages': []});
    // What the server says once support blocked the account.
    rig.api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [], 'active': null, 'blocked': {'until': null}});
    rig.session.send('a');
    rig.session.send('b');
    rig.session.send('c');
    socket.push({'type': 'error', 'code': 'BAD_REQUEST', 'message': 'body must be at most 60 lines', 'client_id': 'client-3'});
    socket.push({'type': 'error', 'code': 'CHAT_BLOCKED', 'message': 'Blocked', 'client_id': 'client-2'});
    socket.push({'type': 'error', 'code': 'CHAT_RESOLVED', 'message': 'This chat has ended.', 'client_id': 'client-1'});
    await settle(tester, 3);
    final byId = {for (final item in rig.session.pending) item.clientId: item};
    expect([byId['client-1']!.failed, byId['client-1']!.error, byId['client-1']!.retryable], [true, 'This chat has ended', false]);
    expect([byId['client-2']!.error, byId['client-3']!.error], ['Chat is paused for this account', 'body must be at most 60 lines']);
    expect(rig.session.blocked, isNotNull);
    expect(rig.session.current!.resolved, isTrue);
    expect(rig.session.canReply, isFalse);
    // Retry sends the same message (same client id) again; Delete drops it.
    rig.session.discard('client-2');
    expect(rig.session.pending.map((p) => p.clientId), ['client-1', 'client-3']);
    rig.session.dispose();
  });

  testWidgets('typing: support\'s shows for 6 s (another one extends it, a message ends it); ours goes out at most every 3 s', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    socket.push({'type': 'typing', 'conversation_id': convId, 'name': 'Asha'});
    socket.push({'type': 'typing', 'conversation_id': otherConvId, 'name': 'Ravi'});
    await settle(tester, 1);
    expect(rig.session.typingName, 'Asha');
    await tester.pump(const Duration(seconds: 4));
    socket.push({'type': 'typing', 'conversation_id': convId, 'name': 'Asha'});
    await settle(tester, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(rig.session.typingName, 'Asha', reason: 'the second frame started the 6 s again');
    await tester.pump(const Duration(seconds: 2));
    expect(rig.session.typingName, isNull);
    socket.push({'type': 'typing', 'conversation_id': convId, 'name': null});
    await settle(tester, 1);
    expect(rig.session.typingName, 'Support');
    socket.push({'type': 'message', 'message': messageJson(3, sender: 'staff', author: 'Asha'), 'conversation': conversationJson(lastSeq: 3)});
    await settle(tester, 1);
    expect(rig.session.typingName, isNull);

    rig.session.typing();
    rig.now = rig.now.add(const Duration(seconds: 1));
    rig.session.typing();
    rig.now = rig.now.add(const Duration(milliseconds: 1999));
    rig.session.typing();
    expect(socket.framesOf('typing'), hasLength(1));
    rig.now = rig.now.add(const Duration(milliseconds: 1));
    rig.session.typing();
    expect(socket.framesOf('typing'), hasLength(2));
    rig.session.dispose();
  });

  testWidgets('read receipts: a second after support\'s newest message shows, only while the screen is in front', (tester) async {
    final rig = _Rig(active: conversationJson(lastSeq: 2, userRead: 1));
    final socket = await rig.open(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(socket.framesOf('read'), isEmpty, reason: 'not on screen yet');
    rig.session.visible = true;
    await tester.pump(const Duration(milliseconds: 900));
    expect(socket.framesOf('read'), isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(socket.framesOf('read').single, {'type': 'read', 'conversation_id': convId, 'seq': 2});
    expect(rig.session.current!.userLastReadSeq, 2);
    // Support reads ours: "Seen".
    socket.push({'type': 'read', 'conversation_id': convId, 'by': 'staff', 'seq': 1});
    await settle(tester, 1);
    expect(rig.session.current!.staffLastReadSeq, 1);
    expect(rig.session.thread.seenSeq(rig.session.current!.staffLastReadSeq), 1);
    rig.session.visible = false;
    socket.push({'type': 'message', 'message': messageJson(3, sender: 'staff'), 'conversation': conversationJson(lastSeq: 3)});
    await settle(tester, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(socket.framesOf('read'), hasLength(1), reason: 'in the background nothing is marked read');
    rig.session.dispose();
  });

  testWidgets('the background: the socket closes a minute later; back in front it reconnects and syncs', (tester) async {
    final rig = _Rig();
    final socket = await rig.open(tester);
    rig.session.appPaused();
    await tester.pump(const Duration(seconds: 59));
    expect(socket.closedByApp, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(socket.closedByApp, isTrue);
    expect(rig.session.status, ChatLinkStatus.paused);
    await tester.pump(const Duration(minutes: 5));
    expect(rig.server.attempts, 1);
    rig.session.appResumed();
    await settle(tester, 1);
    expect(rig.server.attempts, 2);
    rig.server.last.ready();
    await settle(tester, 1);
    expect(rig.server.last.framesOf('sync').single, {'type': 'sync', 'conversation_id': convId, 'after_seq': 2});
    // Back within the minute: the open socket just catches up.
    rig.session.appPaused();
    await tester.pump(const Duration(seconds: 30));
    rig.session.appResumed();
    await settle(tester, 1);
    expect(rig.server.attempts, 2);
    expect(rig.server.last.framesOf('sync'), hasLength(2));
    rig.session.dispose();
  });

  testWidgets('ready brings the active chat when the list had none, and a block', (tester) async {
    final rig = _Rig();
    rig.api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [], 'active': null, 'blocked': null});
    rig.session.start();
    await settle(tester, 2);
    expect(rig.session.current, isNull);
    rig.server.last.ready(active: conversationJson(lastSeq: 2), blocked: {'until': '2026-12-30T00:00:00.000Z'});
    await settle(tester, 3);
    expect(rig.session.current!.id, convId);
    expect(rig.session.messages, hasLength(2));
    expect(rig.session.blocked!.until, '2026-12-30T00:00:00.000Z');
    expect(rig.session.canReply, isFalse);
    rig.server.last.push({'type': 'unblocked'});
    await settle(tester, 1);
    expect(rig.session.blocked, isNull);
    rig.session.dispose();
  });
}
