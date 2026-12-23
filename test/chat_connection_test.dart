import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/features/chat/chat_api.dart';
import 'package:printbot/features/chat/chat_connection.dart';
import 'package:printbot/features/chat/chat_labels.dart';
import 'package:printbot/features/chat/chat_models.dart';
import 'package:printbot/features/chat/chat_thread.dart';

import 'support/chat_fakes.dart';

/// The live chat's rules without a screen (nestPrintbotBackend docs/live-chat.md, "The contract for the Flutter app"):
/// the connection's state machine (every close code, backoff, the fallback, token refresh, pause and resume), the
/// thread (order and dedupe by seq, gaps, pending messages) and the wording. Time is the test's fake clock.

/// A connection to a fake server: no jitter (random 0.5), a token that a refresh replaces.
class _Rig {
  _Rig({double random = 0.5}) {
    connection = ChatConnection(
      listener: listener,
      http: http,
      uri: () => Uri.parse('ws://127.0.0.1:3100/v1/api/chat/ws'),
      token: () async => token,
      refresh: () async {
        refreshes++;
        if (refreshError != null) throw refreshError!;
        token = 'tok-${refreshes + 1}';
      },
      connector: server.connect,
      random: () => random,
    );
  }

  final server = FakeChatServer();
  final http = FakeChatHttp();
  final listener = RecordingListener();
  late final ChatConnection connection;
  String? token = 'tok-1';
  int refreshes = 0;
  Object? refreshError;
}

Future<void> flush(WidgetTester tester) => tester.pump(Duration.zero);

Future<void> wait(WidgetTester tester, Duration duration) async {
  await tester.pump(duration);
  await flush(tester);
}

/// Starts [rig] and brings its first socket to `ready`.
Future<FakeSocket> _open(WidgetTester tester, _Rig rig) async {
  rig.connection.start();
  await flush(tester);
  rig.server.last.ready();
  await flush(tester);
  return rig.server.last;
}

void main() {
  group('the connection', () {
    testWidgets('the token goes only in the first frame (never in the URL); ready, then a sync from the newest seq', (tester) async {
      final rig = _Rig()..listener.cursor = (conversationId: convId, afterSeq: 7);
      rig.connection.start();
      await flush(tester);
      expect(rig.listener.statuses, [ChatLinkStatus.connecting]);
      expect(rig.server.uris.single.toString(), 'ws://127.0.0.1:3100/v1/api/chat/ws');
      expect(rig.server.uris.single.query, isEmpty);
      expect(rig.server.last.sent, [
        {'type': 'auth', 'token': 'tok-1'},
      ]);
      expect(rig.connection.live, isFalse);
      expect(rig.connection.send(convId, 'early', 'client-early-1'), isFalse, reason: 'nothing goes out before ready');
      rig.server.last.ready();
      await flush(tester);
      expect(rig.listener.statuses.last, ChatLinkStatus.open);
      expect(rig.listener.events, contains('ready'));
      expect(rig.server.last.framesOf('sync'), [
        {'type': 'sync', 'conversation_id': convId, 'after_seq': 7},
      ]);
      expect(rig.connection.send(convId, 'Hi', 'client-1234'), isTrue);
      rig.connection.typing(convId);
      expect(rig.connection.read(convId, 3), isTrue);
      expect(rig.server.last.sent.skip(2), [
        {'type': 'send', 'conversation_id': convId, 'body': 'Hi', 'client_id': 'client-1234'},
        {'type': 'typing', 'conversation_id': convId},
        {'type': 'read', 'conversation_id': convId, 'seq': 3},
      ]);
      rig.connection.stop();
      expect(rig.server.last.closedByApp, isTrue);
      expect(rig.listener.statuses.last, ChatLinkStatus.stopped);
    });

    testWidgets('chatSocketUri: http → ws, https → wss, the config path, never a query', (tester) async {
      const config = ChatConfig(enabled: true);
      expect(chatSocketUri(config, origin: 'https://api.printbot.cloud').toString(), 'wss://api.printbot.cloud/v1/api/chat/ws');
      expect(chatSocketUri(config, origin: 'http://127.0.0.1:3100').toString(), 'ws://127.0.0.1:3100/v1/api/chat/ws');
      // A ws_path that would leave the API's host is ignored.
      expect(ChatConfig.fromJson({...configJson(), 'ws_path': '//evil.example/x'}).wsPath, '/v1/api/chat/ws');
      expect(ChatConfig.fromJson({...configJson(), 'ws_path': 'https://evil.example/x'}).wsPath, '/v1/api/chat/ws');
    });

    testWidgets('4401: refresh the token and reconnect at once with the new one', (tester) async {
      final rig = _Rig();
      final first = await _open(tester, rig);
      first.drop(4401);
      await flush(tester);
      expect(rig.refreshes, 1);
      await flush(tester);
      expect(rig.server.attempts, 2);
      expect(rig.server.last.sent.first, {'type': 'auth', 'token': 'tok-2'});
      expect(rig.listener.statuses, containsAllInOrder([ChatLinkStatus.open, ChatLinkStatus.reconnecting]));
      rig.connection.stop();
    });

    testWidgets('4401 and the refresh is refused: signed out, no reconnect', (tester) async {
      final rig = _Rig()..refreshError = ApiError.sessionExpired;
      final first = await _open(tester, rig);
      first.drop(4401);
      await wait(tester, const Duration(minutes: 2));
      expect(rig.listener.signedOut, 1);
      expect(rig.listener.statuses.last, ChatLinkStatus.stopped);
      expect(rig.server.attempts, 1);
    });

    testWidgets('4401 and the refresh fails for the network: back off and try again', (tester) async {
      final rig = _Rig()..refreshError = ApiError.network;
      final first = await _open(tester, rig);
      first.drop(4401);
      await wait(tester, const Duration(milliseconds: 999));
      expect(rig.server.attempts, 1);
      await wait(tester, const Duration(milliseconds: 1));
      expect(rig.server.attempts, 2);
      expect(rig.listener.signedOut, 0);
      rig.connection.stop();
    });

    testWidgets('4403: this account may not chat; never reconnects', (tester) async {
      final rig = _Rig();
      rig.connection.start();
      await flush(tester);
      rig.server.last.drop(4403);
      await wait(tester, const Duration(minutes: 5));
      expect(rig.server.attempts, 1);
      expect(rig.listener.statuses.last, ChatLinkStatus.stopped);
      expect(rig.listener.signedOut, 0);
    });

    testWidgets('4429: too many sockets or frames; waits 30 s', (tester) async {
      final rig = _Rig();
      final first = await _open(tester, rig);
      first.drop(4429);
      await wait(tester, const Duration(seconds: 29));
      expect(rig.server.attempts, 1);
      expect(rig.listener.statuses.last, ChatLinkStatus.reconnecting);
      await wait(tester, const Duration(seconds: 1));
      expect(rig.server.attempts, 2);
      rig.connection.stop();
    });

    testWidgets('1012: the server restarts; reconnect now', (tester) async {
      final rig = _Rig();
      final first = await _open(tester, rig);
      first.drop(1012);
      await flush(tester);
      await flush(tester);
      expect(rig.server.attempts, 2);
      rig.connection.stop();
    });

    testWidgets('1001 / 1006 / a dropped connection: back off 1, 2, 4, 8, 16, 30, 30 s; reset after 30 s open', (tester) async {
      final rig = _Rig();
      var socket = await _open(tester, rig);
      final delays = <int>[];
      for (final code in [1006, 1001, null, 1006, 1006, 1006, 1006]) {
        socket.drop(code);
        await flush(tester);
        final before = rig.server.attempts;
        var waited = 0;
        while (rig.server.attempts == before) {
          await wait(tester, const Duration(milliseconds: 100));
          waited += 100;
        }
        delays.add(waited);
        socket = rig.server.last;
        socket.ready();
        await flush(tester);
      }
      expect(delays, [1000, 2000, 4000, 8000, 16000, 30000, 30000]);
      // Open for 30 s: the next drop starts from 1 s again.
      await wait(tester, ChatConnection.stableAfter);
      socket.drop(1006);
      await wait(tester, const Duration(seconds: 1));
      expect(rig.server.attempts, 9);
      rig.connection.stop();
    });

    testWidgets('jitter keeps each wait within ±25 %', (tester) async {
      for (final (random, early, due) in [(0.0, 749, 750), (1.0, 1249, 1250)]) {
        final rig = _Rig(random: random);
        final first = await _open(tester, rig);
        first.drop(1006);
        await wait(tester, Duration(milliseconds: early));
        expect(rig.server.attempts, 1, reason: 'random $random');
        await wait(tester, Duration(milliseconds: due - early));
        expect(rig.server.attempts, 2, reason: 'random $random');
        rig.connection.stop();
      }
    });

    testWidgets('three connects in a row without ready: the HTTP fallback (send + poll) until the next resume', (tester) async {
      final rig = _Rig()..listener.cursor = (conversationId: convId, afterSeq: 4);
      rig.server.refuse = true;
      rig.connection.start();
      await flush(tester);
      await wait(tester, const Duration(seconds: 1));
      await wait(tester, const Duration(seconds: 2));
      expect(rig.server.attempts, 3);
      expect(rig.connection.usingFallback, isTrue);
      expect(rig.listener.statuses.last, ChatLinkStatus.fallback);
      expect(rig.http.calls, ['poll $convId after=4 wait=25']);
      expect(rig.connection.live, isTrue);

      // A poll answer: messages and typing.
      rig.http.polls.last.complete(ChatPollResult(conversation: conversation(lastSeq: 5), messages: [message(5, sender: 'staff')], typing: true, typingName: 'Asha'));
      await flush(tester);
      expect(rig.listener.events, containsAllInOrder(['messages 5', 'typing Asha']));
      expect(rig.http.calls.last, 'poll $convId after=4 wait=25', reason: 'the cursor is the listener\'s (still 4 here)');

      // Sends, reads, typing and catching up go over HTTP.
      expect(rig.connection.send(convId, 'Hi', 'client-fallback-1'), isTrue);
      rig.connection.typing(convId);
      expect(rig.connection.read(convId, 5), isTrue);
      rig.connection.sync(convId, 5);
      await flush(tester);
      expect(rig.http.calls, containsAll(['post $convId client-fallback-1', 'typing $convId', 'read $convId 5', 'conversation $convId after=5 before=null']));
      expect(rig.listener.events, contains('ack client-fallback-1 10'));

      // A send the server refuses comes back as an error with its client id.
      rig.http.postError = const ApiError(code: 'HTTP_429', message: 'Too many messages', status: 429, retryAfterSeconds: 4, reason: 'CHAT_RATE_LIMITED');
      rig.connection.send(convId, 'Again', 'client-fallback-2');
      await flush(tester);
      expect(rig.listener.events, contains('error CHAT_RATE_LIMITED client-fallback-2 4'));

      // Resume: the socket again, from a fresh start.
      rig.server.refuse = false;
      rig.connection.resume();
      await flush(tester);
      expect(rig.connection.usingFallback, isFalse);
      expect(rig.server.attempts, 4);
      rig.server.last.ready();
      await flush(tester);
      expect(rig.listener.statuses.last, ChatLinkStatus.open);
      rig.connection.stop();
    });

    testWidgets('the poll backs off on errors and stops when the session is over', (tester) async {
      final rig = _Rig()..listener.cursor = (conversationId: convId, afterSeq: 1);
      rig.server.refuse = true;
      rig.connection.start();
      await wait(tester, const Duration(seconds: 3));
      expect(rig.http.polls, hasLength(1));
      rig.http.polls.last.completeError(ApiError.network);
      await wait(tester, const Duration(milliseconds: 1999));
      expect(rig.http.polls, hasLength(1));
      await wait(tester, const Duration(milliseconds: 1));
      expect(rig.http.polls, hasLength(2), reason: 'again after 2 s');
      rig.http.polls.last.completeError(ApiError.sessionExpired);
      await wait(tester, const Duration(minutes: 1));
      expect(rig.listener.signedOut, 1);
      expect(rig.listener.statuses.last, ChatLinkStatus.stopped);
      expect(rig.http.polls, hasLength(2));
    });

    testWidgets('a socket that never says ready in 15 s counts as a failed connect', (tester) async {
      final rig = _Rig();
      rig.connection.start();
      await flush(tester);
      await wait(tester, ChatConnection.readyTimeout);
      expect(rig.server.sockets.first.closedByApp, isTrue);
      expect(rig.connection.failures, 1);
      await wait(tester, const Duration(seconds: 1));
      expect(rig.server.attempts, 2);
      rig.connection.stop();
    });

    testWidgets('token_expiring: refresh, then a fresh auth on the same socket', (tester) async {
      final rig = _Rig();
      final socket = await _open(tester, rig);
      socket.push({'type': 'token_expiring', 'in': 60});
      await flush(tester);
      await flush(tester);
      expect(rig.refreshes, 1);
      expect(socket.framesOf('auth'), [
        {'type': 'auth', 'token': 'tok-1'},
        {'type': 'auth', 'token': 'tok-2'},
      ]);
      expect(rig.server.attempts, 1);
      rig.connection.stop();
    });

    testWidgets('resync: a sync from where we are', (tester) async {
      final rig = _Rig()..listener.cursor = (conversationId: convId, afterSeq: 2);
      final socket = await _open(tester, rig);
      rig.listener.cursor = (conversationId: convId, afterSeq: 9);
      socket.push({'type': 'resync'});
      await flush(tester);
      expect(socket.framesOf('sync').map((frame) => frame['after_seq']), [2, 9]);
      rig.connection.stop();
    });

    testWidgets('pause closes the socket (nothing reconnects in the background); resume reconnects and syncs', (tester) async {
      final rig = _Rig()..listener.cursor = (conversationId: convId, afterSeq: 3);
      final socket = await _open(tester, rig);
      rig.connection.pause();
      expect(socket.closedByApp, isTrue);
      expect(socket.appCloseCode, 1000);
      expect(rig.listener.statuses.last, ChatLinkStatus.paused);
      expect(rig.connection.send(convId, 'x', 'client-paused'), isFalse);
      await wait(tester, const Duration(minutes: 3));
      expect(rig.server.attempts, 1);
      rig.connection.resume();
      await flush(tester);
      expect(rig.server.attempts, 2);
      rig.server.last.ready();
      await flush(tester);
      expect(rig.server.last.framesOf('sync').single['after_seq'], 3);
      // Back in front while the socket is still open: just catch up.
      rig.connection.resume();
      await flush(tester);
      expect(rig.server.attempts, 2);
      expect(rig.server.last.framesOf('sync'), hasLength(2));
      rig.connection.stop();
    });

    testWidgets('every server frame reaches the listener; junk and unknown frames are ignored', (tester) async {
      final rig = _Rig();
      final socket = await _open(tester, rig);
      socket.push({'type': 'ack', 'client_id': 'client-1', 'message': messageJson(3, clientId: 'client-1'), 'conversation': conversationJson(lastSeq: 3)});
      socket.push({'type': 'message', 'message': messageJson(4, sender: 'staff'), 'conversation': conversationJson(lastSeq: 4)});
      socket.push({'type': 'messages', 'conversation': conversationJson(lastSeq: 6), 'messages': [messageJson(5), messageJson(6)]});
      socket.push({'type': 'conversation', 'conversation': conversationJson(status: 'resolved')});
      socket.push({'type': 'typing', 'conversation_id': convId, 'name': 'Asha'});
      socket.push({'type': 'read', 'conversation_id': convId, 'by': 'staff', 'seq': 6});
      socket.push({'type': 'blocked', 'until': '2026-12-30T00:00:00.000Z'});
      socket.push({'type': 'unblocked'});
      socket.push({'type': 'error', 'code': 'CHAT_RATE_LIMITED', 'message': 'Too many messages', 'client_id': 'client-2', 'retry_after': 3});
      socket.push({'type': 'pong'});
      socket.push({'type': 'something-newer'});
      socket.push({'type': 'read', 'conversation_id': convId, 'by': 'nobody', 'seq': 1});
      await flush(tester);
      expect(rig.listener.events.skip(1), [
        'ack client-1 3',
        'message 4',
        'messages 5,6',
        'conversation resolved',
        'typing Asha',
        'read staff 6',
        'blocked 2026-12-30T00:00:00.000Z',
        'unblocked',
        'error CHAT_RATE_LIMITED client-2 3',
      ]);
      rig.connection.stop();
    });
  });

  group('the thread', () {
    test('ordered by seq, one message per seq, deduplicated across frames', () {
      final thread = ChatThread();
      expect(thread.add(convId, [message(3), message(1), message(2)]), isTrue);
      expect(thread.add(convId, [message(2), message(3)]), isFalse, reason: 'the same messages again change nothing');
      expect(thread.add(convId, [message(4, conversation: otherConvId)]), isFalse, reason: 'another conversation is ignored');
      expect(thread.messages.map((m) => m.seq), [1, 2, 3]);
      expect(thread.newestSeq, 3);
      expect(thread.oldestSeq, 1);
      expect(thread.hasOlder, isFalse);
      thread.add(convId, [message(9)]);
      expect(thread.hasOlder, isFalse);
      final later = ChatThread()..add(convId, [message(40), message(41)]);
      expect(later.hasOlder, isTrue);
    });

    test('a stored message with our client_id ends its pending bubble (the ack may be lost)', () {
      final thread = ChatThread();
      thread.putPending(PendingMessage(clientId: 'client-a', body: 'Hi', createdAt: DateTime(2026)));
      thread.putPending(PendingMessage(clientId: 'client-b', body: 'Again', createdAt: DateTime(2026)));
      thread.add(convId, [message(1, clientId: 'client-a')]);
      expect(thread.pending.map((p) => p.clientId), ['client-b']);
      // A copy without the client id (from a sync) keeps the one we know.
      thread.add(convId, [message(1)]);
      expect(thread.messages.single.clientId, 'client-a');
    });

    test('gaps: the end of the unbroken run, or the newest when the conversation has more', () {
      final thread = ChatThread()..add(convId, [message(1), message(2), message(5)]);
      expect(thread.missingAfter(5), 2);
      thread.add(convId, [message(3), message(4)]);
      expect(thread.missingAfter(5), isNull);
      expect(thread.missingAfter(8), 5);
      expect(ChatThread().missingAfter(3), isNull, reason: 'nothing loaded: the page loads it, not a sync from 0');
    });

    test('Seen and read receipts', () {
      final thread = ChatThread()..add(convId, [message(1), message(2, sender: 'staff'), message(3), message(4, sender: 'system')]);
      expect(thread.newestFromSupport, 4);
      expect(thread.seenSeq(2), isNull, reason: 'our last message is 3');
      expect(thread.seenSeq(3), 3);
    });

    test('conversation pointers only move forward', () {
      final before = conversation(lastSeq: 9, staffRead: 7, userRead: 8);
      final stale = conversation(lastSeq: 6, staffRead: 5, userRead: 4, assigned: 'Asha');
      final merged = before.mergedWith(stale);
      expect([merged.lastSeq, merged.staffLastReadSeq, merged.userLastReadSeq, merged.assignedName], [9, 7, 8, 'Asha']);
    });
  });

  group('wording and text', () {
    test('links: only https, trailing punctuation outside, never HTML', () {
      expect(splitLinks('See https://printbot.cloud/help/refunds. Or http://x.test'), [
        (text: 'See ', href: null),
        (text: 'https://printbot.cloud/help/refunds', href: 'https://printbot.cloud/help/refunds'),
        (text: '. Or http://x.test', href: null),
      ]);
      expect(splitLinks('<b>bold</b> <a href="https://x.test">x</a>').where((p) => p.href != null).map((p) => p.href), ['https://x.test']);
      expect(splitLinks('(https://printbot.cloud)').map((p) => p.text), ['(', 'https://printbot.cloud', ')']);
      expect(linksIn('a https://a.test b https://b.test/x?y=1'), ['https://a.test', 'https://b.test/x?y=1']);
      expect(splitLinks('https://'), [(text: 'https://', href: null)], reason: 'no host: plain text');
    });

    test('office hours, opening times and the status line', () {
      final config = ChatConfig.fromJson(configJson());
      expect(summarizeHours(config.hours), 'Mon–Sat, 9:00\u202Fam – 7:00\u202Fpm');
      expect(summarizeHours(const [ChatHours(day: 'mon', label: 'Monday', open: '09:00', close: '13:00'), ChatHours(day: 'tue', label: 'Tuesday', open: '10:00', close: '18:00')]),
          'Mon, 9:00\u202Fam – 1:00\u202Fpm · Tue, 10:00\u202Fam – 6:00\u202Fpm');
      expect(summarizeHours(const [ChatHours(day: 'sun', label: 'Sunday')]), isNull);
      final now = DateTime(2026, 12, 23, 20);
      expect(formatOpensAt(DateTime(2026, 12, 24, 9).toUtc().toIso8601String(), now: now), 'tomorrow at 9:00\u202Fam');
      expect(formatOpensAt(DateTime(2026, 12, 23, 21).toUtc().toIso8601String(), now: now), 'today at 9:00\u202Fpm');
      expect(formatOpensAt(DateTime(2026, 12, 28, 9).toUtc().toIso8601String(), now: now), 'Monday at 9:00\u202Fam');
      expect(formatOpensAt(DateTime(2027, 1, 4, 9).toUtc().toIso8601String(), now: now), '4 Jan at 9:00\u202Fam');
      expect(supportAvailability(ChatConfig.fromJson(configJson())).line, 'Online · usually replies in a few minutes');
      expect(supportAvailability(ChatConfig.fromJson(configJson(staffOnline: false))).line, "Open now · we'll reply as soon as someone's free");
      expect(supportAvailability(ChatConfig.fromJson(configJson(openNow: false))).line, "We're away · leave a message");
      expect(supportAvailability(ChatConfig.fromJson(configJson(openNow: false, opensAt: DateTime(2026, 12, 24, 9).toUtc().toIso8601String())), now: now).line,
          "We're away · back tomorrow at 9:00\u202Fam");
    });

    test('message rules as the server checks them', () {
      final config = ChatConfig.fromJson(configJson());
      expect(messageProblem('   ', config), 'Write a message first.');
      expect(messageProblem('ok', config), isNull);
      expect(messageProblem('x' * 2001, config), 'Keep it under 2,000 characters.');
      expect(messageProblem(List.filled(61, 'line').join('\n'), config), 'Keep it under 60 lines.');
      expect(characterCount(1850, 2000), '1,850 / 2,000');
      expect(dayLabel(DateTime(2026, 12, 23, 9).toUtc().toIso8601String(), now: DateTime(2026, 12, 23, 20)), 'Today');
      expect(dayLabel(DateTime(2026, 12, 22, 9).toUtc().toIso8601String(), now: DateTime(2026, 12, 23, 20)), 'Yesterday');
      expect(dayLabel(DateTime(2026, 12, 20, 9).toUtc().toIso8601String(), now: DateTime(2026, 12, 23, 20)), '20 Dec 2026');
      expect(staffLabel('Asha'), 'Asha · PrintBot');
      expect(staffLabel(null), 'PrintBot support');
    });

    test('config, overview and topics read leniently', () {
      final config = ChatConfig.fromJson({'enabled': true});
      expect(config.topics.map((t) => t.value), ['order', 'payment', 'printing', 'account', 'shop', 'other']);
      expect(config.topicsFor(shop: false).map((t) => t.value), isNot(contains('shop')));
      expect(config.topicsFor(shop: true).map((t) => t.value), contains('shop'));
      expect(config.maxLength, 2000);
      expect(ChatConfig.fromJson({'enabled': 'yes'}).enabled, isFalse);
      final overview = ChatOverview.fromJson({
        'items': [conversationJson(status: 'resolved'), conversationJson(id: otherConvId)],
        'active': conversationJson(id: otherConvId),
        'blocked': {'until': null},
      });
      expect(overview.past.single.id, convId);
      expect(overview.active!.id, otherConvId);
      expect(overview.blocked, isNotNull);
      expect(overview.blocked!.until, isNull);
      expect(ChatOverview.fromJson({'items': []}).blocked, isNull);
    });
  });
}
