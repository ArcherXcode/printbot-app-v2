import 'package:dio/dio.dart' show CancelToken;

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/config.dart';
import '../../core/format.dart';
import 'chat_models.dart';

/// What the connection needs over HTTP: the fallback (send + long poll) and catching up. [ChatApi] is the real one;
/// tests give a fake.
abstract interface class ChatHttp {
  Future<({ChatMessage message, ChatConversation? conversation})> postMessage(String conversationId, String body, String clientId);
  Future<ChatConversation?> markRead(String conversationId, int seq);
  Future<void> typing(String conversationId);
  Future<ChatPage> conversation(String conversationId, {int? limit, int? beforeSeq, int? afterSeq});
  Future<ChatPollResult> poll(String conversationId, int afterSeq, {int wait, CancelToken? cancel});
}

/// Live chat routes for customers and shops (`/v1/api/chat`, docs/live-chat.md "Routes"), over the app's API client:
/// the access token, one refresh on a 401, the envelope and errors as everywhere else.
class ChatApi implements ChatHttp {
  ChatApi(this.client);
  final ApiClient client;

  static String _id(String id) => Uri.encodeComponent(id);

  /// Public: whether there is a chat here at all, office hours, limits and topics. A 404 (the route group is off, so
  /// Node answers) throws like any error: the caller hides the chat.
  Future<ChatConfig> config() async => ChatConfig.fromJson(await configJson());

  /// The same, as the server sent it (kept as the phone's saved copy).
  Future<Json> configJson() async => asJson(await client.get('/chat/config'));

  Future<ChatOverview> conversations({int limit = 20}) async => ChatOverview.fromJson(asJson(await client.get('/chat/conversations', query: {'limit': limit})));

  /// Starts a chat, or adds the message to the active one (`created: false`). Outside office hours: 409 CHAT_CLOSED.
  Future<ChatStarted> start({required String message, String? topic, String? orderId, required String clientId}) async =>
      _started(await client.post('/chat/conversations', {'message': message, 'topic': ?topic, 'order_id': ?orderId, 'client_id': clientId}));

  /// The away form: a new conversation marked `source: offline` (or the message added to the active one), and an email.
  Future<ChatStarted> offline({required String message, required String topic, String? orderId, required String clientId}) async =>
      _started(await client.post('/chat/offline', {'message': message, 'topic': topic, 'order_id': ?orderId, 'client_id': clientId}));

  static ChatStarted _started(Object? data) {
    final json = asJson(data);
    final conversation = ChatConversation.tryParse(json['conversation']);
    if (conversation == null) throw const FormatException('no conversation in the answer');
    return ChatStarted(conversation: conversation, message: ChatMessage.tryParse(json['message']), created: json['created'] != false);
  }

  @override
  Future<ChatPage> conversation(String conversationId, {int? limit, int? beforeSeq, int? afterSeq}) async {
    final json = asJson(await client.get('/chat/conversations/${_id(conversationId)}', query: {'limit': limit, 'before_seq': beforeSeq, 'after_seq': afterSeq}));
    final conversation = ChatConversation.tryParse(json['conversation']);
    if (conversation == null) throw const FormatException('no conversation in the answer');
    return ChatPage(conversation: conversation, messages: ChatMessage.listFrom(json['messages']));
  }

  @override
  Future<({ChatMessage message, ChatConversation? conversation})> postMessage(String conversationId, String body, String clientId) async {
    final json = asJson(await client.post('/chat/conversations/${_id(conversationId)}/messages', {'body': body, 'client_id': clientId}));
    final message = ChatMessage.tryParse(json['message']);
    if (message == null) throw const FormatException('no message in the answer');
    return (message: message, conversation: ChatConversation.tryParse(json['conversation']));
  }

  @override
  Future<ChatConversation?> markRead(String conversationId, int seq) async =>
      ChatConversation.tryParse(asJson(await client.post('/chat/conversations/${_id(conversationId)}/read', {'seq': seq}))['conversation']);

  @override
  Future<void> typing(String conversationId) => client.post('/chat/conversations/${_id(conversationId)}/typing');

  Future<ChatConversation?> end(String conversationId) async =>
      ChatConversation.tryParse(asJson(await client.post('/chat/conversations/${_id(conversationId)}/end'))['conversation']);

  /// The long poll: answers at once with newer messages, otherwise after the first change or [wait] seconds.
  @override
  Future<ChatPollResult> poll(String conversationId, int afterSeq, {int wait = 25, CancelToken? cancel}) async {
    final json = asJson(await client.send(
      'GET',
      '/chat/poll',
      query: {'conversation_id': conversationId, 'after_seq': afterSeq, 'wait': wait},
      // The server holds the request up to `wait` seconds.
      timeout: Duration(seconds: wait + 15),
      cancelToken: cancel,
    ));
    final typing = json['typing'];
    return ChatPollResult(
      conversation: ChatConversation.tryParse(json['conversation']),
      messages: ChatMessage.listFrom(json['messages']),
      typing: typing is Map,
      typingName: typing is Map ? asString(typing['name']) : null,
    );
  }

  /// The account's recent orders for "Which order?": a customer's own, or the shop's (newest first, 20).
  Future<List<ChatOrderChoice>> recentOrders({required bool shop}) async {
    final page = PageOf.fromJson(await client.get(shop ? '/vendor/orders' : '/orders/history', query: {'limit': 20}), (json) => json);
    return [
      for (final order in page.items)
        if (asString(order['id']) != null)
          ChatOrderChoice(
            id: asString(order['id'])!,
            label: [
              orderRef(order['id']),
              (shop ? asString(order['customer_name']) ?? 'Customer' : asString(order['vendor_name']) ?? 'Shop'),
              if (formatDateTimeOf(order['created_at']) != null) formatDateTimeOf(order['created_at'])!,
            ].join(' · '),
          ),
    ];
  }
}

/// The live channel's address: the API's origin with http → ws and https → wss, and the config's path
/// (`wss://api.printbot.cloud/v1/api/chat/ws`). The token never goes in it.
Uri chatSocketUri(ChatConfig config, {String? origin}) {
  final base = Uri.parse(origin ?? AppConfig.apiOrigin);
  return base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: config.wsPath, query: null);
}
