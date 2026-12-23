import '../../core/format.dart';
import 'chat_models.dart';

/// Wording for the chat, as the web app says it (reactPrintbotDashboard src/modules/chat/labels.ts). Times are the
/// app's customer format ("9:00 am"), in this phone's time zone.

const _dayShort = {'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu', 'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun'};
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sept', 'Oct', 'Nov', 'Dec'];

/// "09:00" → "9:00 am" (office hours as the server lists them).
String hourLabel(String value) {
  final parts = value.split(':');
  final h = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
  final m = parts.length > 1 ? int.tryParse(parts[1]) : null;
  if (h == null || m == null) return value;
  return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2, '0')}\u202F${h >= 12 ? 'pm' : 'am'}';
}

/// "Mon–Sat, 9:00 am – 7:00 pm" from the week (consecutive days with the same hours grouped); null when every day is
/// closed.
String? summarizeHours(List<ChatHours> hours) {
  final groups = <({String from, String to, String range})>[];
  for (var i = 0; i < hours.length; i++) {
    final day = hours[i];
    if (day.open == null || day.close == null) continue;
    final range = '${hourLabel(day.open!)} – ${hourLabel(day.close!)}';
    final last = groups.isEmpty ? null : groups.last;
    final previous = i > 0 ? hours[i - 1] : null;
    if (last != null && last.range == range && previous != null && previous.day == last.to) {
      groups[groups.length - 1] = (from: last.from, to: day.day, range: range);
    } else {
      groups.add((from: day.day, to: day.day, range: range));
    }
  }
  if (groups.isEmpty) return null;
  return groups.map((group) {
    final from = _dayShort[group.from] ?? group.from;
    final to = _dayShort[group.to] ?? group.to;
    return '${group.from == group.to ? from : '$from–$to'}, ${group.range}';
  }).join(' · ');
}

/// "today at 9:00 am", "tomorrow at 9:00 am", "Monday at 9:00 am", "26 Dec at 9:00 am"; null when it isn't a date.
String? formatOpensAt(String iso, {DateTime? now}) {
  final at = parseDate(iso);
  if (at == null) return null;
  final today = (now ?? DateTime.now()).toLocal();
  final day = DateTime(at.year, at.month, at.day);
  final days = day.difference(DateTime(today.year, today.month, today.day)).inDays;
  final time = formatTime(at)!;
  final when = switch (days) {
    <= 0 => 'today',
    1 => 'tomorrow',
    < 7 => _weekdays[at.weekday - 1],
    _ => '${at.day} ${_months[at.month - 1]}',
  };
  return '$when at $time';
}

/// The status line under "PrintBot support": who's there and how soon they reply.
({bool online, String line}) supportAvailability(ChatConfig config, {DateTime? now}) {
  if (config.openNow) {
    return config.staffOnline
        ? (online: true, line: 'Online · usually replies in a few minutes')
        : (online: true, line: "Open now · we'll reply as soon as someone's free");
  }
  final back = config.opensAt != null ? formatOpensAt(config.opensAt!, now: now) : null;
  return (online: false, line: back != null ? "We're away · back $back" : "We're away · leave a message");
}

/// The day separator in the thread: "Today", "Yesterday" or "24 Dec 2026"; empty when it isn't a date.
String dayLabel(String? iso, {DateTime? now}) {
  final date = parseDate(iso);
  if (date == null) return '';
  final today = (now ?? DateTime.now()).toLocal();
  final key = DateTime(date.year, date.month, date.day);
  final todayKey = DateTime(today.year, today.month, today.day);
  if (key == todayKey) return 'Today';
  if (key == todayKey.subtract(const Duration(days: 1))) return 'Yesterday';
  return formatDate(date)!;
}

/// Checks a message as the server does: 1–max characters after trimming, at most max lines. Null when it's fine.
String? messageProblem(String text, ChatConfig config) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 'Write a message first.';
  if (trimmed.runes.length > config.maxLength) return 'Keep it under ${_grouped(config.maxLength)} characters.';
  if ('\n'.allMatches(trimmed).length + 1 > config.maxLines) return 'Keep it under ${config.maxLines} lines.';
  return null;
}

/// 2000 → "2,000" (Indian grouping for the numbers a chat shows).
String _grouped(int value) {
  final digits = value.toString();
  if (digits.length <= 3) return digits;
  final head = digits.substring(0, digits.length - 3);
  final tail = digits.substring(digits.length - 3);
  final pairs = <String>[];
  for (var end = head.length; end > 0; end -= 2) {
    pairs.insert(0, head.substring(end - 2 < 0 ? 0 : end - 2, end));
  }
  return '${pairs.join(',')},$tail';
}

/// "1,850 / 2,000": the composer's count near the limit.
String characterCount(int length, int max) => '${_grouped(length)} / ${_grouped(max)}';

/// "Until 24 Dec 2026, 6:00 pm" for a block's end.
String blockedLine(String? until) {
  final date = formatDateTimeOf(until);
  return date != null
      ? 'PrintBot support has paused chat for this account until $date.'
      : 'PrintBot support has paused chat for this account.';
}

/// Who wrote a run of messages from PrintBot: "Asha · PrintBot" or "PrintBot support".
String staffLabel(String? name) => name != null && name.trim().isNotEmpty ? '${name.trim()} · PrintBot' : 'PrintBot support';

/// A part of a message: plain text, or an https:// link ([href] set).
typedef ChatTextPart = ({String text, String? href});

final _link = RegExp(r'''https://[^\s<>"']+''');
final _trailing = RegExp(r'''[.,;:!?)\]}'"]+$''');

/// Splits a message into text and https:// links (http:// and anything else stay text; trailing punctuation stays
/// outside the link). Never interprets HTML or Markdown.
List<ChatTextPart> splitLinks(String text) {
  final parts = <ChatTextPart>[];
  var last = 0;
  for (final match in _link.allMatches(text)) {
    var url = match.group(0)!;
    final trailing = _trailing.firstMatch(url)?.group(0) ?? '';
    if (trailing.isNotEmpty) url = url.substring(0, url.length - trailing.length);
    if (match.start > last) parts.add((text: text.substring(last, match.start), href: null));
    final uri = Uri.tryParse(url);
    final valid = uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
    parts.add((text: url, href: valid ? url : null));
    last = match.start + url.length;
  }
  if (last < text.length) parts.add((text: text.substring(last), href: null));
  return parts;
}

/// The links in a message, for screen readers' actions.
List<String> linksIn(String text) => [for (final part in splitLinks(text)) ?part.href];
