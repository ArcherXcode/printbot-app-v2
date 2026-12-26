import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/push/push_payload.dart';
import 'package:printbot/features/chat/chat_api.dart';
import 'package:printbot/features/chat/chat_availability.dart';
import 'package:printbot/features/chat/chat_connection.dart';
import 'package:printbot/screens/customer/chat.dart';
import 'package:printbot/screens/customer/notifications.dart' show NotificationsScreen, notificationKind;
import 'package:printbot/screens/customer/support.dart';
import 'package:printbot/screens/customer/support_ticket.dart';

import 'support/chat_fakes.dart';
import 'support/sign_in_fakes.dart';

/// The chat screen and Help's entry (nestPrintbotBackend docs/live-chat.md, "The contract for the Flutter app") on a
/// fake API and a fake socket server: every state (start form, away form, live conversation, sending and its errors,
/// ended, blocked, unavailable, load error, reconnecting, earlier chats), the store checks in light and dark and at
/// 200 % text, and where `support.chat` notifications lead.

const ticketId = 'd0000000-0000-4000-8000-000000000001';
const chatPath = '/support/chat?ticket=$ticketId';

/// Whether a chat can start from the request: `open`, `waiting` (until [availableAt]) or `solved`.
Map<String, Object?> ticketState(String state, {DateTime? availableAt}) =>
    {'id': ticketId, 'can_chat': state == 'open', 'state': state, 'available_at': availableAt == null ? null : iso(availableAt)};

class _Chat {
  _Chat({String role = 'USER'}) : api = FakeApi(role: role);
  final FakeApi api;
  final server = FakeChatServer();
  late SignInApp app;

  /// The API with chat on, office hours open, and [active] (or nothing) as the account's chat.
  void routes({
    Map<String, Object?>? config,
    Map<String, Object?>? active,
    List<Map<String, Object?>> messages = const [],
    List<Map<String, Object?>> past = const [],
    Map<String, Object?>? blocked,
    int configStatus = 200,
    Map<String, Object?>? ticket,
    String ticketStatus = 'open',
  }) {
    api.routes['GET /chat/config'] = (_) => configStatus == 200 ? Reply.ok(config ?? configJson()) : Reply.fail(configStatus, 'Not Found', code: 'HTTP_$configStatus');
    api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [?active, ...past], 'active': active, 'blocked': blocked, 'ticket': ?ticket});
    api.routes['GET /support/tickets/$ticketId'] = (_) => Reply.ok({
          'id': ticketId,
          'user_id': 'u1',
          'subject': 'Refund is late',
          'category': 'refund',
          'subcategory': 'refund_delay',
          'status': ticketStatus,
          'created_at': iso(DateTime.now().subtract(const Duration(hours: 2))),
          'messages': [
            {'id': 'tm1', 'sender_type': 'user', 'sender_id': 'u1', 'message': 'My refund is late', 'message_type': 'text', 'created_at': iso(DateTime.now())},
          ],
        });
    if (active != null) api.routes['GET /chat/conversations/${active['id']}'] = (_) => Reply.ok({'conversation': active, 'messages': messages});
    api.routes['GET /support/tickets'] = (_) => Reply.ok({'items': [], 'page': 1, 'limit': 50, 'total': 0});
    api.routes['GET /orders/history'] = (_) => Reply.ok({'items': [], 'page': 1, 'limit': 20, 'total': 0});
  }

  Future<void> pump(WidgetTester tester, {String path = chatPath, Brightness brightness = Brightness.light, double textScale = 1}) async {
    await tester.runAsync(() async => app = await create(path));
    await app.pump(tester, brightness: brightness, textScale: textScale);
  }

  Future<SignInApp> create(String path) => SignInApp.create(
      api: api,
      phone: FakePhone(),
      signIn: true,
      initial: path,
      screens: {
        '/support': (_) => const SupportScreen(),
        '/support/chat': (state) => ChatScreen(ticketId: state.uri.queryParameters['ticket']),
        '/support/create': (_) => const Scaffold(body: Text('new support request')),
        '/support/ticket/:id': (state) => state.pathParameters['id'] == ticketId
            ? const SupportTicketScreen(ticketId: ticketId)
            : Scaffold(body: Text('request ${state.pathParameters['id']}')),
      },
      extraOverrides: [
        chatConnectionFactoryProvider.overrideWith((ref) => (listener, config) => ChatConnection(
              listener: listener,
              http: ref.watch(chatApiProvider),
              uri: () => chatSocketUri(config()),
              token: () async => 'tok',
              refresh: () async {},
              connector: server.connect,
              random: () => 0.5,
            )),
      ],
    );

  FakeSocket get socket => server.last;
}

/// Taps [finder] and lets the screen settle.
Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

void main() {
  group('Help: "Chat with us"', () {
    for (final (name, status, config) in [
      ('a 404 (the route group is off)', 404, null),
      ('enabled: false', 200, configJson(enabled: false)),
      ('a server error', 500, null),
    ]) {
      testWidgets('hidden on $name', (tester) async {
        final chat = _Chat()..routes(configStatus: status, config: config);
        await chat.pump(tester, path: '/support');
        expect(find.text('Get help'), findsOneWidget);
        expect(find.text('Chat with PrintBot support'), findsNothing);
        expect(chat.api.calls, contains('GET /chat/config'));
        await finish(tester);
      });
    }

    testWidgets('no chat is offered directly: only the way back to one that is open, with unread replies', (tester) async {
      final chat = _Chat()..routes();
      await chat.pump(tester, path: '/support');
      expect(find.text('Get help'), findsOneWidget);
      expect(find.text('Chat with PrintBot support'), findsNothing);
      expect(find.text('Chat with us'), findsNothing);
      await finish(tester);

      final replied = _Chat()..routes(active: conversationJson(lastSeq: 3, unread: 2), messages: [messageJson(1)]);
      await replied.pump(tester, path: '/support');
      expect(find.text('PrintBot replied · 2 new messages'), findsOneWidget);
      expect(find.bySemanticsLabel('Open chat, 2 new messages'), findsOneWidget);
      await tap(tester, find.text('Open chat · 2 new'));
      expect(find.byType(ChatScreen), findsOneWidget);
      await finish(tester);
    });
  });

  group('a support request: the chat after an hour', () {
    const path = '/support/ticket/$ticketId';

    testWidgets('new: says from when; no button', (tester) async {
      final chat = _Chat()..routes(ticket: ticketState('waiting', availableAt: DateTime.now().add(const Duration(minutes: 40))));
      await chat.pump(tester, path: path);
      expect(find.textContaining("We're looking at this. If it isn't solved by"), findsOneWidget);
      expect(find.text('Chat with us'), findsNothing);
      // The hour passes while the page is open.
      chat.routes(ticket: ticketState('open'));
      await tester.pump(const Duration(minutes: 41));
      await settle(tester);
      expect(find.text('Chat with us'), findsOneWidget);
      await finish(tester);
    });

    for (final role in ['USER', 'VENDOR']) {
      testWidgets('unsolved after an hour ($role): the chat starts, tied to the request', (tester) async {
        final chat = _Chat(role: role)..routes(ticket: ticketState('open'));
        var started = <String, dynamic>{};
        chat.api.routes['POST /chat/conversations'] = (body) {
          started = body;
          return Reply.ok({'conversation': conversationJson(lastSeq: 1, ticketId: ticketId), 'message': messageJson(1, body: body['message'] as String), 'created': true}, status: 201);
        };
        await chat.pump(tester, path: path);
        expect(find.text('Still not solved? Chat with us'), findsOneWidget);
        await tap(tester, find.text('Chat with us'));
        await tester.enterText(find.byType(EditableText).last, 'Still waiting');
        await settle(tester);
        await tap(tester, find.bySemanticsLabel('Start chat'));
        expect(started['ticket_id'], ticketId);
        await finish(tester);
      });
    }

    testWidgets('outside office hours: "Leave a message"', (tester) async {
      final chat = _Chat()..routes(config: configJson(openNow: false), ticket: ticketState('open'));
      await chat.pump(tester, path: path);
      expect(find.text('Leave a message'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('its chat is open: the way back; one about another request: says so', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(ticketId: ticketId, unread: 1), ticket: ticketState('open'));
      await chat.pump(tester, path: path);
      expect(find.text('Open chat · 1 new'), findsOneWidget);
      await finish(tester);
      final other = _Chat()..routes(active: conversationJson(ticketId: 'another'), ticket: ticketState('open'));
      await other.pump(tester, path: path);
      expect(find.text('You have a chat open about another request'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('solved, or no chat on this server: nothing', (tester) async {
      final solved = _Chat()..routes(ticket: ticketState('solved'), ticketStatus: 'resolved');
      await solved.pump(tester, path: path);
      expect(find.text('Chat with us'), findsNothing);
      await finish(tester);
      final off = _Chat()..routes(configStatus: 404);
      await off.pump(tester, path: path);
      expect(find.text('My refund is late'), findsOneWidget);
      expect(find.text('Chat with us'), findsNothing);
      await finish(tester);
    });

    testWidgets('the chat screen without a request or an open chat points to Help, and still lists earlier chats', (tester) async {
      final chat = _Chat()..routes(past: [conversationJson(id: otherConvId, status: 'resolved', lastMessage: 'Thanks!')]);
      await chat.pump(tester, path: '/support/chat');
      expect(find.text('Chat starts from a support request.'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Thanks!'), findsOneWidget);
      await finish(tester);
    });
  });

  group('the chat screen', () {
    testWidgets('start form → Start chat → the conversation, live: replies, a link, line breaks, typing, Seen', (tester) async {
      final chat = _Chat()..routes();
      var started = <String, dynamic>{};
      chat.api.routes['POST /chat/conversations'] = (body) {
        started = body;
        return Reply.ok({'conversation': conversationJson(lastSeq: 1), 'message': messageJson(1, body: body['message'] as String, clientId: body['client_id'] as String), 'created': true}, status: 201);
      };
      await chat.pump(tester);
      expect(find.text('Hi Ananya, how can we help?'), findsOneWidget);
      expect(find.text("What's it about? (optional)"), findsOneWidget);
      expect(find.text('My shop'), findsNothing, reason: 'customers don\'t see the shop topic');
      // Nothing written: the button stays off.
      await tap(tester, find.bySemanticsLabel('Start chat'));
      expect(chat.api.calls, isNot(contains('POST /chat/conversations')));
      await tap(tester, find.text('A payment or refund'));
      await tester.enterText(find.byType(EditableText), 'My refund is late');
      await settle(tester);
      await tap(tester, find.bySemanticsLabel('Start chat'));
      expect(started['message'], 'My refund is late');
      expect(started['topic'], 'payment');
      expect(started['ticket_id'], ticketId);
      expect(started['client_id'], isA<String>());
      expect(find.text('My refund is late'), findsOneWidget);
      expect(find.text('End chat'), findsOneWidget);

      chat.socket.ready(active: conversationJson(lastSeq: 1));
      await settle(tester);
      expect(chat.socket.sent.first['type'], 'auth');
      chat.socket.push({'type': 'typing', 'conversation_id': convId, 'name': 'Asha'});
      await settle(tester);
      expect(find.text('Asha is typing…'), findsOneWidget);
      expect(find.bySemanticsLabel('Asha is typing'), findsOneWidget);
      chat.socket.push({
        'type': 'message',
        'message': messageJson(2, sender: 'staff', author: 'Asha', body: 'Hi! Refunds take 5 to 7 days.\nTrack it at https://printbot.cloud/help/refunds. <b>Thanks</b>'),
        'conversation': conversationJson(lastSeq: 2, assigned: 'Asha'),
      });
      chat.socket.push({'type': 'read', 'conversation_id': convId, 'by': 'staff', 'seq': 1});
      await settle(tester);
      expect(find.text('Asha is typing…'), findsNothing, reason: 'the reply ends it');
      expect(find.text('Asha · PrintBot'), findsOneWidget);
      expect(find.text('Asha is helping you'), findsOneWidget);
      expect(find.textContaining('· Seen'), findsOneWidget);
      // Plain text: the line break kept, the tag shown as written, only the https link a link.
      final rich = tester.widgetList<RichText>(find.byType(RichText)).firstWhere((text) => text.text.toPlainText().contains('Refunds take'));
      expect(rich.text.toPlainText(), 'Hi! Refunds take 5 to 7 days.\nTrack it at https://printbot.cloud/help/refunds. <b>Thanks</b>');
      final links = <String>[];
      rich.text.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) links.add(span.text!);
        return true;
      });
      expect(links, ['https://printbot.cloud/help/refunds']);
      // Screen readers: the whole message as one label, the link as an action.
      final node = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Asha from PrintBot support: Hi! Refunds take')));
      expect(node.getSemanticsData().customSemanticsActionIds, isNotEmpty);
      // Read receipts go out a second after it shows.
      await tester.pump(const Duration(seconds: 1));
      expect(chat.socket.framesOf('read').last, {'type': 'read', 'conversation_id': convId, 'seq': 2});
      await finish(tester);
    });

    testWidgets('typing in the composer tells support at most every 3 s; Send shows "Sending…", then the stored message', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 1, userRead: 1), messages: [messageJson(1, body: 'Earlier')]);
      await chat.pump(tester);
      chat.socket.ready();
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'H');
      await tester.enterText(find.byType(EditableText), 'Hi');
      await settle(tester);
      expect(chat.socket.framesOf('typing'), hasLength(1));
      await tester.enterText(find.byType(EditableText), 'Hi there\nsecond line');
      await settle(tester);
      await tap(tester, find.bySemanticsLabel('Send'));
      expect(find.text('Sending…'), findsOneWidget);
      final send = chat.socket.framesOf('send').single;
      expect(send['body'], 'Hi there\nsecond line');
      chat.socket.push({'type': 'ack', 'client_id': send['client_id'], 'message': messageJson(2, body: 'Hi there\nsecond line', clientId: send['client_id'] as String), 'conversation': conversationJson(lastSeq: 2)});
      await settle(tester);
      expect(find.text('Sending…'), findsNothing);
      expect(find.text('Hi there\nsecond line'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a refused message: "Not sent", Retry sends the same client id again, Delete drops it', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 1), messages: [messageJson(1)]);
      await chat.pump(tester);
      chat.socket.ready();
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'Spam spam');
      await settle(tester);
      await tap(tester, find.bySemanticsLabel('Send'));
      final clientId = chat.socket.framesOf('send').single['client_id'];
      chat.socket.push({'type': 'error', 'code': 'BAD_REQUEST', 'message': 'That message can’t be sent.', 'client_id': clientId});
      await settle(tester);
      expect(find.text('Not sent: That message can’t be sent.'), findsOneWidget);
      await tap(tester, find.text('Retry'));
      expect(chat.socket.framesOf('send').map((frame) => frame['client_id']), [clientId, clientId]);
      expect(find.text('Sending…'), findsOneWidget);
      chat.socket.push({'type': 'error', 'code': 'BAD_REQUEST', 'message': 'That message can’t be sent.', 'client_id': clientId});
      await settle(tester);
      await tap(tester, find.text('Delete'));
      expect(find.text('Spam spam'), findsNothing);
      await finish(tester);
    });

    testWidgets('older messages: "Earlier messages", and scrolling to the top loads them too (before_seq)', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 12, userRead: 12), messages: [for (var seq = 11; seq <= 12; seq++) messageJson(seq, body: 'Message $seq')]);
      await chat.pump(tester);
      expect(find.text('Message 12'), findsOneWidget);
      chat.api.routes['GET /chat/conversations/$convId'] = (_) => Reply.ok({
            'conversation': conversationJson(lastSeq: 12),
            'messages': [for (var seq = 1; seq <= 10; seq++) messageJson(seq, body: 'Message $seq')],
          });
      await tap(tester, find.text('Earlier messages'));
      expect(find.text('Message 10'), findsOneWidget);
      expect(find.text('Earlier messages'), findsNothing, reason: 'seq 1 is here: nothing older');

      final long = _Chat()..routes(active: conversationJson(lastSeq: 60, userRead: 60), messages: [for (var seq = 11; seq <= 60; seq++) messageJson(seq, body: 'Message $seq')]);
      await long.pump(tester);
      long.api.routes['GET /chat/conversations/$convId'] = (_) => Reply.ok({
            'conversation': conversationJson(lastSeq: 60),
            'messages': [for (var seq = 1; seq <= 10; seq++) messageJson(seq, body: 'Message $seq')],
          });
      await tester.scrollUntilVisible(find.text('Message 1'), 600, scrollable: find.byType(Scrollable).first);
      expect(find.text('Message 1'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('outside office hours: the away form (topic required), then "Thanks, we got your message"', (tester) async {
      final chat = _Chat()..routes(config: configJson(openNow: false, opensAt: DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String()));
      var sent = <String, dynamic>{};
      chat.api.routes['POST /chat/offline'] = (body) {
        sent = body;
        return Reply.ok({'conversation': conversationJson(lastSeq: 1, source: 'offline', topic: body['topic'] as String), 'message': messageJson(1, body: body['message'] as String), 'created': true}, status: 201);
      };
      await chat.pump(tester);
      expect(find.textContaining("We're away right now. We're back tomorrow at"), findsOneWidget);
      expect(find.textContaining('Chat hours: Mon–Sat, 9:00\u202Fam – 7:00\u202Fpm.'), findsOneWidget);
      await tap(tester, find.text('Leave a message'));
      expect(find.text("Choose what it's about."), findsOneWidget);
      expect(find.text('Write a message first.'), findsOneWidget);
      expect(chat.api.calls, isNot(contains('POST /chat/offline')));
      await tap(tester, find.text('My account'));
      await tester.enterText(find.byType(EditableText), 'Please change my phone number');
      await settle(tester);
      await tap(tester, find.text('Leave a message'));
      expect(sent['topic'], 'account');
      expect(sent['ticket_id'], ticketId);
      expect(sent['message'], 'Please change my phone number');
      expect(find.text('Thanks, we got your message'), findsOneWidget);
      expect(find.text('Please change my phone number'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('office hours end while starting (409 CHAT_CLOSED): the away form, with the message kept', (tester) async {
      final chat = _Chat()..routes();
      chat.api.routes['POST /chat/conversations'] = (_) => Reply.fail(409, 'Chat is closed right now. Leave a message instead.', code: 'CHAT_CLOSED');
      await chat.pump(tester);
      await tester.enterText(find.byType(EditableText), 'Is my order ready?');
      await settle(tester);
      await tap(tester, find.bySemanticsLabel('Start chat'));
      expect(find.text("What's it about?"), findsOneWidget);
      expect(find.text('Leave a message'), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Is my order ready?');
      await finish(tester);
    });

    testWidgets('End chat: asks first, then read-only with "Chat again" (back to the start form)', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 1, assigned: 'Asha'), messages: [messageJson(1)]);
      chat.api.routes['POST /chat/conversations/$convId/end'] = (_) => Reply.ok({'conversation': conversationJson(lastSeq: 2, status: 'resolved', canReply: false)}, status: 201);
      await chat.pump(tester);
      chat.socket.ready();
      await settle(tester);
      await tap(tester, find.text('End chat'));
      expect(find.text('End this chat?'), findsOneWidget);
      await tap(tester, find.text('Yes, end chat'));
      expect(chat.api.calls, contains('POST /chat/conversations/$convId/end'));
      expect(find.text('This chat has ended.'), findsOneWidget);
      expect(find.text('End chat'), findsNothing);
      expect(find.byType(EditableText), findsNothing, reason: 'no composer on an ended chat');
      chat.api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [conversationJson(status: 'resolved', lastMessage: 'Hello')], 'active': null, 'blocked': null});
      await tap(tester, find.text('Chat again'));
      expect(find.text('Hi Ananya, how can we help?'), findsOneWidget);
      expect(find.text('Earlier chats'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('earlier chats open read-only; Back returns to the start', (tester) async {
      final chat = _Chat()..routes(past: [conversationJson(id: otherConvId, status: 'resolved', topic: 'order', lastMessage: 'Thanks!')]);
      chat.api.routes['GET /chat/conversations/$otherConvId'] = (_) => Reply.ok({
            'conversation': conversationJson(id: otherConvId, status: 'resolved', canReply: false, ticketId: 't9'),
            'messages': [
              messageJson(1, conversation: otherConvId, body: 'Where is my order?'),
              messageJson(2, conversation: otherConvId, sender: 'system', kind: 'event', event: 'ticket', ticketId: 't9', body: 'PrintBot support made this chat a support request.'),
            ],
          });
      await chat.pump(tester);
      await tap(tester, find.text('Thanks!'));
      expect(find.text('Where is my order?'), findsOneWidget);
      expect(find.textContaining('You can keep writing in your support request.'), findsOneWidget);
      await tap(tester, find.text('View request'));
      expect(find.text('request t9'), findsOneWidget);
      chat.app.router.pop();
      await settle(tester);
      await tap(tester, find.text('Back'));
      expect(find.text('Hi Ananya, how can we help?'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('blocked: the notice with the date, no way to write (also in an open chat)', (tester) async {
      final chat = _Chat()..routes(blocked: {'until': '2026-12-30T12:30:00.000Z'});
      await chat.pump(tester);
      expect(find.text("You can't use chat right now"), findsOneWidget);
      expect(find.textContaining('has paused chat for this account until 30 Dec'), findsOneWidget);
      expect(find.textContaining('support@printbot.cloud'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await finish(tester);

      final open = _Chat()..routes(active: conversationJson(lastSeq: 1, canReply: false), messages: [messageJson(1, body: 'Before the block')], blocked: {'until': null});
      await open.pump(tester);
      expect(find.text('Before the block'), findsOneWidget);
      expect(find.text("You can't use chat right now"), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('End chat'), findsNothing);
      // Support blocks while the chat is open: the composer goes.
      final live = _Chat()..routes(active: conversationJson(lastSeq: 1), messages: [messageJson(1)]);
      await live.pump(tester);
      live.socket.ready();
      await settle(tester);
      expect(find.byType(EditableText), findsOneWidget);
      live.api.routes['GET /chat/conversations'] = (_) => Reply.ok({'items': [], 'active': conversationJson(lastSeq: 1, canReply: false), 'blocked': {'until': null}});
      live.socket.push({'type': 'blocked', 'until': null});
      await settle(tester);
      expect(find.text("You can't use chat right now"), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await finish(tester);
    });

    testWidgets('no chat on this server (404): says so, with the way back to Help', (tester) async {
      final chat = _Chat()..routes(configStatus: 404);
      await chat.pump(tester);
      expect(find.text("Chat isn't available right now."), findsOneWidget);
      expect(chat.server.attempts, 0, reason: 'no socket without a chat');
      await finish(tester);
    });

    testWidgets("a conversation that won't load: Try again", (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 1));
      chat.api.routes['GET /chat/conversations/$convId'] = (_) => Reply.fail(500, 'Server error');
      await chat.pump(tester);
      expect(find.text("Couldn't load this chat."), findsOneWidget);
      chat.api.routes['GET /chat/conversations/$convId'] = (_) => Reply.ok({'conversation': conversationJson(lastSeq: 1), 'messages': [messageJson(1, body: 'Back again')]});
      await tap(tester, find.text('Try again'));
      expect(find.text('Back again'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the list itself fails: "Couldn\'t open the chat." and Try again', (tester) async {
      final chat = _Chat()..routes();
      chat.api.routes['GET /chat/conversations'] = (_) => Reply.fail(500, 'Server error');
      await chat.pump(tester);
      expect(find.text("Couldn't open the chat."), findsOneWidget);
      chat.routes();
      await tap(tester, find.text('Try again'));
      expect(find.text('Hi Ananya, how can we help?'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the socket drops: "Reconnecting…" until it is back', (tester) async {
      final chat = _Chat()..routes(active: conversationJson(lastSeq: 1), messages: [messageJson(1)]);
      await chat.pump(tester);
      chat.socket.ready();
      await settle(tester);
      expect(find.textContaining('Reconnecting'), findsNothing);
      chat.socket.drop(1006);
      await settle(tester, 2);
      expect(find.text('Reconnecting… Messages send when you’re back.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester, 2);
      chat.socket.ready();
      await settle(tester);
      expect(find.textContaining('Reconnecting'), findsNothing);
      await finish(tester);
    });

    testWidgets('shops see the shop topic and their own greeting', (tester) async {
      final chat = _Chat(role: 'VENDOR')..routes();
      await chat.pump(tester);
      expect(find.text('My shop'), findsOneWidget);
      expect(find.textContaining('Ask about orders, payouts, printing or your shop.'), findsOneWidget);
      await finish(tester);
    });
  });

  group('store checks', () {
    final states = <String, Future<_Chat> Function(WidgetTester tester, Brightness brightness, double textScale)>{
      'the start form': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(past: [conversationJson(id: otherConvId, status: 'resolved', lastMessage: 'Thanks!')]);
        await chat.pump(tester, brightness: brightness, textScale: textScale);
        return chat;
      },
      'the away form': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(config: configJson(openNow: false));
        await chat.pump(tester, brightness: brightness, textScale: textScale);
        await tap(tester, find.text('Leave a message'));
        return chat;
      },
      'a live conversation (typing, a link, Seen, an unsent message)': (tester, brightness, textScale) async {
        final chat = _Chat()
          ..routes(active: conversationJson(lastSeq: 3, staffRead: 1, userRead: 3, assigned: 'Asha'), messages: [
            messageJson(1, body: 'My refund is late'),
            messageJson(2, sender: 'staff', author: 'Asha', body: 'Sorry! See https://printbot.cloud/help/refunds\nIt takes 5 to 7 days.'),
            messageJson(3, sender: 'system', kind: 'event', event: 'joined', body: 'Asha from PrintBot support joined the chat.'),
          ]);
        await chat.pump(tester, brightness: brightness, textScale: textScale);
        chat.socket.ready();
        await settle(tester);
        await tester.enterText(find.byType(EditableText), 'Did it go through?');
        await settle(tester);
        await tap(tester, find.bySemanticsLabel('Send'));
        chat.socket.push({'type': 'error', 'code': 'BAD_REQUEST', 'message': 'Try again.', 'client_id': chat.socket.framesOf('send').single['client_id']});
        chat.socket.push({'type': 'typing', 'conversation_id': convId, 'name': 'Asha'});
        await settle(tester);
        return chat;
      },
      'an ended chat': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(active: conversationJson(lastSeq: 2, status: 'resolved', canReply: false), messages: [messageJson(1), messageJson(2, sender: 'user', kind: 'event', event: 'ended', body: 'You ended the chat.')]);
        await chat.pump(tester, brightness: brightness, textScale: textScale);
        return chat;
      },
      'blocked': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(blocked: {'until': null});
        await chat.pump(tester, brightness: brightness, textScale: textScale);
        return chat;
      },
      'a request with its chat': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(ticket: ticketState('open'));
        await chat.pump(tester, path: '/support/ticket/$ticketId', brightness: brightness, textScale: textScale);
        return chat;
      },
      'a new request, before the chat': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(ticket: ticketState('waiting', availableAt: DateTime.now().add(const Duration(minutes: 40))));
        await chat.pump(tester, path: '/support/ticket/$ticketId', brightness: brightness, textScale: textScale);
        return chat;
      },
      'the chat screen without a request': (tester, brightness, textScale) async {
        final chat = _Chat()..routes();
        await chat.pump(tester, path: '/support/chat', brightness: brightness, textScale: textScale);
        return chat;
      },
      'Help with the chat entry': (tester, brightness, textScale) async {
        final chat = _Chat()..routes(active: conversationJson(lastSeq: 2, unread: 1));
        await chat.pump(tester, path: '/support', brightness: brightness, textScale: textScale);
        return chat;
      },
    };
    for (final entry in states.entries) {
      for (final brightness in Brightness.values) {
        testWidgets('${entry.key} in ${brightness.name}: contrast, tap targets, labels', (tester) async {
          final handle = tester.ensureSemantics();
          await entry.value(tester, brightness, 1);
          await expectStoreChecks(tester);
          handle.dispose();
          await finish(tester);
        });
      }
      testWidgets('${entry.key} at 200% text: nothing overflows', (tester) async {
        await entry.value(tester, Brightness.light, 2);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });
    }
  });

  group('support.chat notifications', () {
    test('open the chat for customers and shops; admins keep their requests', () {
      final payload = readPushPayload({'type': 'support.chat', 'notification_id': 'n1'});
      expect(pushTargetFor(payload, Role.user), const PushPathTarget('/support/chat'));
      expect(pushTargetFor(payload, Role.vendor), const PushPathTarget('/support/chat'));
      expect(pushTargetFor(payload, Role.admin), const PushPathTarget('/more/tickets', tab: true));
      expect(pushTargetFor(readPushPayload({'event_type': 'support.chat'}), Role.user), const PushPathTarget('/support/chat'));
      expect(pushTargetFor(readPushPayload({'type': 'support.message', 'ticket_id': 't1'}), Role.user), const PushPathTarget('/support/ticket/t1'));
      expect(isChatReply('SUPPORT.CHAT'), isTrue);
      expect(notificationKind('support.chat').title, 'Reply from PrintBot support');
    });

    testWidgets('a support.chat row in Notifications opens the chat', (tester) async {
      final chat = _Chat()..routes();
      chat.api.routes['GET /notifications/history'] = (_) => Reply.ok({
            'items': [
              {'id': 'n1', 'type': 'support.chat', 'message': 'PrintBot support replied to your chat.', 'created_at': iso(DateTime.now())},
            ],
            'page': 1,
            'limit': 30,
            'total': 1,
          });
      chat.api.routes['PATCH /notifications/n1/read'] = (_) => Reply.ok({});
      await tester.runAsync(() async {
        chat.app = await SignInApp.create(
          api: chat.api,
          phone: FakePhone(),
          signIn: true,
          initial: '/notifications',
          screens: {
            '/notifications': (_) => const NotificationsScreen(),
            '/support/chat': (_) => const Scaffold(body: Text('the chat')),
          },
        );
      });
      await chat.app.pump(tester);
      expect(find.text('Reply from PrintBot support'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^(?!More for).*Reply from PrintBot support')), findsOneWidget);
      await tap(tester, find.text('Reply from PrintBot support'));
      expect(find.text('the chat'), findsOneWidget);
      await finish(tester);
    });
  });
}

