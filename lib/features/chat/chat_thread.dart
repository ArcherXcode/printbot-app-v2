import 'chat_models.dart';

/// A message this phone sent that the server hasn't confirmed yet: shown at once as "Sending", kept with its
/// `client_id` until an `ack` (or the stored message with that `client_id`) replaces it. Sending it again with the same
/// `client_id` never makes a second message.
class PendingMessage {
  const PendingMessage({required this.clientId, required this.body, required this.createdAt, this.failed = false, this.error, this.retryable = true});

  final String clientId, body;
  final DateTime createdAt;

  /// "Not sent · Retry".
  final bool failed;

  /// Why it wasn't sent (the server's words), or null for a lost connection.
  final String? error;

  /// Sent again by itself after a reconnect (a transport failure); false when the server refused it.
  final bool retryable;

  Map<String, Object?> toJson() => {'client_id': clientId, 'body': body, 'created_at': createdAt.toUtc().toIso8601String(), 'failed': failed, 'error': error, 'retryable': retryable};

  static List<PendingMessage> listFrom(Object? json) => [
        for (final item in json is List ? json : const [])
          if (item is Map && item['client_id'] is String && item['body'] is String)
            PendingMessage(
              clientId: item['client_id'] as String,
              body: item['body'] as String,
              createdAt: DateTime.tryParse('${item['created_at']}') ?? DateTime.now(),
              failed: item['failed'] == true,
              error: item['error'] is String ? item['error'] as String : null,
              retryable: item['retryable'] != false,
            ),
      ];

  PendingMessage sending() => PendingMessage(clientId: clientId, body: body, createdAt: createdAt);
  PendingMessage failedWith(String? error, {bool retryable = true}) =>
      PendingMessage(clientId: clientId, body: body, createdAt: createdAt, failed: true, error: error, retryable: retryable);
}

/// The messages of the conversation on screen, kept by `seq` (one message per seq, oldest first), and the unsent ones.
/// Frames come from several server processes, a sync, a poll and the HTTP answers, in any order and more than once:
/// merging is idempotent.
class ChatThread {
  final _bySeq = <int, ChatMessage>{};
  List<ChatMessage>? _sorted;
  final pending = <PendingMessage>[];

  /// Oldest first.
  List<ChatMessage> get messages => _sorted ??= (_bySeq.values.toList()..sort((a, b) => a.seq.compareTo(b.seq)));

  bool get isEmpty => _bySeq.isEmpty;
  int get newestSeq => messages.isEmpty ? 0 : messages.last.seq;
  int get oldestSeq => messages.isEmpty ? 0 : messages.first.seq;

  /// Older messages exist on the server ("Earlier messages").
  bool get hasOlder => messages.isNotEmpty && messages.first.seq > 1;

  void clear() {
    _bySeq.clear();
    _sorted = null;
    pending.clear();
  }

  /// Adds [incoming] messages of [conversationId] (others are ignored), deduplicated by seq and id. A stored message
  /// carrying one of our `client_id`s ends that pending bubble (its `ack` may have been lost). Returns whether anything
  /// changed.
  bool add(String conversationId, Iterable<ChatMessage> incoming) {
    var changed = false;
    for (final message in incoming) {
      if (message.conversationId != conversationId || message.seq <= 0) continue;
      final existing = _bySeq[message.seq];
      if (existing == null || existing.id != message.id || (existing.clientId == null && message.clientId != null)) {
        _bySeq[message.seq] = existing?.clientId != null && message.clientId == null ? message.withClientId(existing!.clientId!) : message;
        changed = true;
      }
      final clientId = message.clientId;
      if (clientId != null) {
        final before = pending.length;
        pending.removeWhere((item) => item.clientId == clientId);
        if (pending.length != before) changed = true;
      }
    }
    if (changed) _sorted = null;
    return changed;
  }

  /// Where the next `sync` should start, or null when nothing is missing: the end of the first unbroken run when there
  /// is a hole between the messages we have (a `seq` more than one past the one before it), else the newest message
  /// when the conversation says there are newer ones ([lastSeq]).
  int? missingAfter(int lastSeq) {
    final list = messages;
    for (var i = 0; i + 1 < list.length; i++) {
      if (list[i + 1].seq > list[i].seq + 1) return list[i].seq;
    }
    // Nothing loaded yet: the conversation's newest page loads it (a sync from 0 would start at the oldest message).
    if (list.isEmpty) return null;
    return lastSeq > list.last.seq ? list.last.seq : null;
  }

  /// The newest message from PrintBot (staff or system), for read receipts; 0 when there is none.
  int get newestFromSupport {
    final list = messages;
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i].sender != 'user') return list[i].seq;
    }
    return 0;
  }

  /// The seq of our last own text message when PrintBot has read it ("Seen" under it), else null.
  int? seenSeq(int staffLastReadSeq) {
    final list = messages;
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i].mine) return staffLastReadSeq >= list[i].seq ? list[i].seq : null;
    }
    return null;
  }

  PendingMessage? pendingFor(String clientId) {
    for (final item in pending) {
      if (item.clientId == clientId) return item;
    }
    return null;
  }

  void putPending(PendingMessage item) {
    final index = pending.indexWhere((p) => p.clientId == item.clientId);
    if (index >= 0) {
      pending[index] = item;
    } else {
      pending.add(item);
    }
  }

  void removePending(String clientId) => pending.removeWhere((p) => p.clientId == clientId);
}
