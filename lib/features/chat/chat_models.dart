import '../../core/api/json.dart';

/// Live chat with PrintBot support: what the API sends (nestPrintbotBackend docs/live-chat.md, "Objects"). Plain data,
/// read leniently: a field of the wrong type becomes its empty value rather than an error.

/// `open`: waiting for PrintBot · `waiting`: PrintBot answered and waits for you · `resolved`: ended (read-only).
class ChatConversation {
  const ChatConversation({
    required this.id,
    this.status = 'open',
    this.source = 'chat',
    this.topic,
    this.orderId,
    this.createdAt,
    this.updatedAt,
    this.lastMessageAt,
    this.resolvedAt,
    this.lastSeq = 0,
    this.userLastReadSeq = 0,
    this.staffLastReadSeq = 0,
    this.unread = 0,
    this.assignedName,
    this.ticketId,
    this.canReply = true,
    this.lastMessage,
  });

  factory ChatConversation.fromJson(Json json) => ChatConversation(
        id: asString(json['id']) ?? '',
        status: asString(json['status']) ?? 'open',
        source: asString(json['source']) ?? 'chat',
        topic: asString(json['topic']),
        orderId: asString(json['order_id']),
        createdAt: asString(json['created_at']),
        updatedAt: asString(json['updated_at']),
        lastMessageAt: asString(json['last_message_at']),
        resolvedAt: asString(json['resolved_at']),
        lastSeq: asInt(json['last_seq']) ?? 0,
        userLastReadSeq: asInt(json['user_last_read_seq']) ?? 0,
        staffLastReadSeq: asInt(json['staff_last_read_seq']) ?? 0,
        unread: asInt(json['unread']) ?? 0,
        assignedName: asString(json['assigned_name']),
        ticketId: asString(json['ticket_id']),
        canReply: asBool(json['can_reply']) ?? false,
        lastMessage: asString(json['last_message']),
      );

  /// The API's shape again (the phone's saved copy of the active chat).
  Json toJson() => {
        'id': id,
        'status': status,
        'source': source,
        'topic': topic,
        'order_id': orderId,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'last_message_at': lastMessageAt,
        'resolved_at': resolvedAt,
        'last_seq': lastSeq,
        'user_last_read_seq': userLastReadSeq,
        'staff_last_read_seq': staffLastReadSeq,
        'unread': unread,
        'assigned_name': assignedName,
        'ticket_id': ticketId,
        'can_reply': canReply,
        'last_message': lastMessage,
      };

  /// A conversation object, or null when [value] isn't one (a missing `conversation` in a frame).
  static ChatConversation? tryParse(Object? value) {
    final json = asJson(value);
    final id = asString(json['id']);
    return id == null || id.isEmpty ? null : ChatConversation.fromJson(json);
  }

  final String id, status, source;
  final String? topic, orderId, createdAt, updatedAt, lastMessageAt, resolvedAt, assignedName, ticketId;
  final int lastSeq, userLastReadSeq, staffLastReadSeq, unread;
  final bool canReply;

  /// Lists only: the newest message, 160 characters.
  final String? lastMessage;

  bool get resolved => status == 'resolved';
  bool get offline => source == 'offline';

  /// The newer copy of the same conversation. Frames can arrive out of order across server processes: the newest seq
  /// and both read pointers only move forward.
  ChatConversation mergedWith(ChatConversation next) {
    if (next.id != id) return next;
    return next.copyWith(
      lastSeq: next.lastSeq > lastSeq ? next.lastSeq : lastSeq,
      userLastReadSeq: next.userLastReadSeq > userLastReadSeq ? next.userLastReadSeq : userLastReadSeq,
      staffLastReadSeq: next.staffLastReadSeq > staffLastReadSeq ? next.staffLastReadSeq : staffLastReadSeq,
      lastMessage: next.lastMessage ?? lastMessage,
    );
  }

  ChatConversation copyWith({String? status, int? lastSeq, int? userLastReadSeq, int? staffLastReadSeq, int? unread, String? lastMessage}) => ChatConversation(
        id: id,
        status: status ?? this.status,
        source: source,
        topic: topic,
        orderId: orderId,
        createdAt: createdAt,
        updatedAt: updatedAt,
        lastMessageAt: lastMessageAt,
        resolvedAt: resolvedAt,
        lastSeq: lastSeq ?? this.lastSeq,
        userLastReadSeq: userLastReadSeq ?? this.userLastReadSeq,
        staffLastReadSeq: staffLastReadSeq ?? this.staffLastReadSeq,
        unread: unread ?? this.unread,
        assignedName: assignedName,
        ticketId: ticketId,
        canReply: canReply,
        lastMessage: lastMessage ?? this.lastMessage,
      );
}

/// One message: `seq` 1, 2, 3 … per conversation without gaps. `sender` `user` is the customer or shop.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.seq,
    this.sender = 'user',
    this.authorName,
    this.kind = 'text',
    this.event,
    this.body = '',
    this.ticketId,
    this.clientId,
    this.createdAt,
  });

  factory ChatMessage.fromJson(Json json) => ChatMessage(
        id: asString(json['id']) ?? '',
        conversationId: asString(json['conversation_id']) ?? '',
        seq: asInt(json['seq']) ?? 0,
        sender: asString(json['sender']) ?? 'system',
        authorName: asString(json['author_name']),
        kind: asString(json['kind']) ?? 'text',
        event: asString(json['event']),
        body: json['body'] is String ? json['body'] as String : '',
        ticketId: asString(json['ticket_id']),
        clientId: asString(json['client_id']),
        createdAt: asString(json['created_at']),
      );

  Json toJson() => {
        'id': id,
        'conversation_id': conversationId,
        'seq': seq,
        'sender': sender,
        'author_name': authorName,
        'kind': kind,
        'event': event,
        'body': body,
        'ticket_id': ticketId,
        'client_id': clientId,
        'created_at': createdAt,
      };

  /// A message object, or null when [value] isn't one (no id or no seq).
  static ChatMessage? tryParse(Object? value) {
    final json = asJson(value);
    final message = ChatMessage.fromJson(json);
    return message.id.isEmpty || message.seq <= 0 ? null : message;
  }

  static List<ChatMessage> listFrom(Object? value) => [
        for (final item in asJsonList(value)) ?tryParse(item),
      ];

  final String id, conversationId, sender, kind, body;
  final int seq;
  final String? authorName, event, ticketId, clientId, createdAt;

  /// The customer's or shop's own message.
  bool get mine => sender == 'user' && kind == 'text';

  /// A line about the chat itself (joined, ended, a support request): shown centred and small.
  bool get isEvent => kind == 'event' || sender == 'system';

  ChatMessage withClientId(String value) => ChatMessage(
        id: id,
        conversationId: conversationId,
        seq: seq,
        sender: sender,
        authorName: authorName,
        kind: kind,
        event: event,
        body: body,
        ticketId: ticketId,
        clientId: value,
        createdAt: createdAt,
      );
}

class ChatTopic {
  const ChatTopic(this.value, this.label, {this.shopsOnly = false});
  final String value, label;
  final bool shopsOnly;
}

/// One weekday of office hours, `open`/`close` "09:00" or null when closed.
class ChatHours {
  const ChatHours({required this.day, required this.label, this.open, this.close});
  final String day, label;
  final String? open, close;
}

/// `GET /chat/config` (public).
class ChatConfig {
  const ChatConfig({
    this.enabled = false,
    this.openNow = false,
    this.staffOnline = false,
    this.timezone = 'Asia/Kolkata',
    this.hours = const [],
    this.closedDates = const [],
    this.opensAt,
    this.closesAt,
    this.maxLength = 2000,
    this.maxLines = 60,
    this.topics = fallbackTopics,
    this.wsPath = '/v1/api/chat/ws',
    this.pollWaitMax = 25,
  });

  factory ChatConfig.fromJson(Json json) {
    final topics = [
      for (final topic in asJsonList(json['topics']))
        if (asString(topic['value']) != null && asString(topic['label']) != null)
          ChatTopic(asString(topic['value'])!, asString(topic['label'])!, shopsOnly: asBool(topic['shops_only']) ?? false),
    ];
    final wsPath = asString(json['ws_path']);
    return ChatConfig(
      enabled: json['enabled'] == true,
      openNow: json['open_now'] == true,
      staffOnline: json['staff_online'] == true,
      timezone: asString(json['timezone']) ?? 'Asia/Kolkata',
      hours: [
        for (final day in asJsonList(json['hours']))
          if (asString(day['day']) != null) ChatHours(day: asString(day['day'])!, label: asString(day['label']) ?? asString(day['day'])!, open: asString(day['open']), close: asString(day['close'])),
      ],
      closedDates: [for (final date in json['closed_dates'] is List ? json['closed_dates'] as List : const []) ?asString(date)],
      opensAt: asString(json['opens_at']),
      closesAt: asString(json['closes_at']),
      maxLength: _positive(json['max_length']) ?? 2000,
      maxLines: _positive(json['max_lines']) ?? 60,
      topics: topics.isEmpty ? fallbackTopics : topics,
      // Only a path on the API's own host: the socket never goes anywhere else.
      wsPath: wsPath != null && wsPath.startsWith('/') && !wsPath.startsWith('//') ? wsPath : '/v1/api/chat/ws',
      pollWaitMax: (_positive(json['poll_wait_max']) ?? 25).clamp(1, 25),
    );
  }

  static int? _positive(Object? value) {
    final number = asInt(value);
    return number != null && number > 0 ? number : null;
  }

  /// Used when the server sends no topics (it always does; this keeps the forms usable).
  static const fallbackTopics = [
    ChatTopic('order', 'An order'),
    ChatTopic('payment', 'A payment or refund'),
    ChatTopic('printing', 'Printing or print quality'),
    ChatTopic('account', 'My account'),
    ChatTopic('shop', 'My shop', shopsOnly: true),
    ChatTopic('other', 'Something else'),
  ];

  final bool enabled, openNow, staffOnline;
  final String timezone, wsPath;
  final List<ChatHours> hours;
  final List<String> closedDates;
  final String? opensAt, closesAt;
  final int maxLength, maxLines, pollWaitMax;
  final List<ChatTopic> topics;

  /// The topics this account may choose (shops see "My shop" too).
  List<ChatTopic> topicsFor({required bool shop}) => [for (final topic in topics) if (shop || !topic.shopsOnly) topic];

  String? topicLabel(String? value) {
    if (value == null) return null;
    for (final topic in topics) {
      if (topic.value == value) return topic.label;
    }
    return null;
  }
}

/// Support blocked this account from chat (`until` null: until they unblock it).
class ChatBlock {
  const ChatBlock({this.until});
  final String? until;

  static ChatBlock? tryParse(Object? value) => value is Map ? ChatBlock(until: asString(value['until'])) : null;
}

/// Whether a chat can start from a support request: only while it isn't solved, and only some time (an hour) after it
/// was raised. `state`: `waiting` (until [availableAt]) · `open` · `solved`.
class ChatTicket {
  const ChatTicket({required this.id, this.canChat = false, this.state = 'solved', this.availableAt});
  final String id, state;
  final bool canChat;
  final String? availableAt;

  bool get waiting => state == 'waiting';

  static ChatTicket? tryParse(Object? value) {
    final json = asJson(value);
    final id = asString(json['id']);
    if (id == null || id.isEmpty) return null;
    return ChatTicket(id: id, canChat: json['can_chat'] == true, state: asString(json['state']) ?? 'solved', availableAt: asString(json['available_at']));
  }
}

/// `GET /chat/conversations`: newest first, the active one (at most one, not resolved) and a block.
class ChatOverview {
  const ChatOverview({this.items = const [], this.active, this.blocked, this.ticket});

  factory ChatOverview.fromJson(Json json) => ChatOverview(
        items: [for (final item in asJsonList(json['items'])) ?ChatConversation.tryParse(item)],
        active: ChatConversation.tryParse(json['active']),
        blocked: ChatBlock.tryParse(json['blocked']),
        ticket: ChatTicket.tryParse(json['ticket']),
      );

  final List<ChatConversation> items;
  final ChatConversation? active;
  final ChatBlock? blocked;

  /// The support request asked about, when one was.
  final ChatTicket? ticket;

  /// Ended chats, for "Earlier chats".
  List<ChatConversation> get past => [for (final item in items) if (item.resolved) item];
}

/// `POST /chat/conversations` and `POST /chat/offline`.
class ChatStarted {
  const ChatStarted({required this.conversation, required this.message, this.created = true});
  final ChatConversation conversation;
  final ChatMessage? message;
  final bool created;
}

/// A conversation with a page of its messages (ascending by seq).
class ChatPage {
  const ChatPage({required this.conversation, required this.messages});
  final ChatConversation conversation;
  final List<ChatMessage> messages;
}

/// `GET /chat/poll`: the HTTP fallback's answer.
class ChatPollResult {
  const ChatPollResult({this.conversation, this.messages = const [], this.typingName, this.typing = false});
  final ChatConversation? conversation;
  final List<ChatMessage> messages;
  final bool typing;
  final String? typingName;
}
