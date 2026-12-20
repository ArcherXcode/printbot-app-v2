/// Formatting shared by every area (expoPrintbotApp lib/format.ts; copy rules: design language §1.3, §1.5, §8, §10).
/// Month names follow the en-IN locale the Expo app formats with (Intl "en-IN": "Sept").
library;

import 'package:intl/intl.dart';

final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _inrWhole = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sept', 'Oct', 'Nov', 'Dec'];

/// A finite number from a number or a numeric string (MariaDB decimals arrive as "12.00"); null otherwise
/// (`toFiniteNumber`).
double? toFiniteNumber(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is String && value.trim().isNotEmpty) {
    final parsed = double.tryParse(value.trim());
    return parsed != null && parsed.isFinite ? parsed : null;
  }
  return null;
}

/// JavaScript's `String(n)`: "2", "2.5", "2.36" (no trailing ".0").
String jsNumber(num value) => value == value.truncateToDouble() && value.abs() < 1e15 ? value.toInt().toString() : value.toString();

/// ₹2 / ₹2.50: whole rupees without decimals, like the Expo app's `formatPrice`. "—" without an amount.
String formatMoney(num? amount) {
  if (amount == null) return '—';
  return amount == amount.roundToDouble() ? _inrWhole.format(amount) : _inr.format(amount);
}

/// [formatMoney] for anything the API sends (numbers or numeric strings), Expo's `formatPrice`.
String formatPrice(Object? value) => formatMoney(toFiniteNumber(value));

/// `₹1,23,456.00`: always two decimals, Indian digit grouping (the admin format, Expo's admin `formatMoney`).
String formatMoneyFixed(Object? value) {
  final amount = toFiniteNumber(value);
  return amount == null ? '—' : _inr.format(amount);
}

/// `₹1.20L` / `₹2.50Cr`: compact money for KPI values that must fit a half-width cell; [formatMoneyFixed] below a lakh.
String formatMoneyCompact(Object? value) {
  final amount = toFiniteNumber(value);
  if (amount == null) return '—';
  if (amount.abs() >= 10000000) return '₹${(amount / 10000000).toStringAsFixed(2)}Cr';
  if (amount.abs() >= 100000) return '₹${(amount / 100000).toStringAsFixed(2)}L';
  return formatMoneyFixed(amount);
}

/// `#3B73B1`: the last six letters and digits of an id, upper case, as everywhere in PrintBot; `#——————` without one.
String orderRef(Object? id) {
  final clean = '${id ?? ''}'.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  if (clean.isEmpty) return '#——————';
  return '#${clean.substring(clean.length > 6 ? clean.length - 6 : 0).toUpperCase()}';
}

/// An API date (ISO string) or a DateTime, in local time; null when it isn't one.
DateTime? parseDate(Object? raw) {
  if (raw is DateTime) return raw.toLocal();
  if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw)?.toLocal();
  return null;
}

String _two(int value) => value.toString().padLeft(2, '0');
String _dayMonth(DateTime date) => '${date.day} ${_months[date.month - 1]}';
String _clock24(DateTime date) => '${_two(date.hour)}:${_two(date.minute)}';
/// Intl en-IN puts a narrow no-break space (U+202F) before "am"/"pm", as the Expo app shows: "8:28\u202Fpm".
const _beforeAmPm = '\u202F';
String _clock12(DateTime date) => '${date.hour % 12 == 0 ? 12 : date.hour % 12}:${_two(date.minute)}$_beforeAmPm${date.hour >= 12 ? 'pm' : 'am'}';

/// Customer format `24 Oct, 3:42 pm` (12 h, U+202F before pm); empty when it isn't a date.
String formatDateTime(Object? value) {
  final date = parseDate(value);
  return date == null ? '' : '${_dayMonth(date)}, ${_clock12(date)}';
}

/// [formatDateTime], or null when it isn't a date (Expo's `formatDateTime` returns null there).
String? formatDateTimeOf(Object? value) {
  final text = formatDateTime(value);
  return text.isEmpty ? null : text;
}

/// `24 Oct 2026`, or null when it isn't a date.
String? formatDate(Object? raw) {
  final date = parseDate(raw);
  return date == null ? null : '${_dayMonth(date)} ${date.year}';
}

/// `3:42 pm`, or null when it isn't a date.
String? formatTime(Object? raw) {
  final date = parseDate(raw);
  return date == null ? null : _clock12(date);
}

/// Admin format `24 Oct 2026, 15:42` (24 h), or null when it isn't a date.
String? formatAdminDateTime(Object? raw) {
  final date = parseDate(raw);
  return date == null ? null : '${_dayMonth(date)} ${date.year}, ${_clock24(date)}';
}

/// `15:42` today, `24 Oct, 15:42` otherwise (dense admin rows).
String formatAdminShort(Object? raw, {DateTime? now}) {
  final date = parseDate(raw);
  if (date == null) return '';
  final today = now ?? DateTime.now();
  final sameDay = today.year == date.year && today.month == date.month && today.day == date.day;
  return sameDay ? _clock24(date) : '${_dayMonth(date)}, ${_clock24(date)}';
}

/// "24 Oct" for chart labels and payout periods, or the raw text when it isn't a date.
String shortDay(String raw) {
  final date = parseDate(raw);
  return date == null ? raw : _dayMonth(date);
}

/// "Just now", "5 min ago", "3 h ago", then the date and time (expoPrintbotApp lib/format.ts `relativeTime`). Takes a
/// DateTime or an API date; empty when it isn't one.
String relativeTime(Object? value, {DateTime? now}) {
  final date = parseDate(value);
  if (date == null) return '';
  final seconds = ((now ?? DateTime.now()).difference(date).inMilliseconds / 1000).round();
  if (seconds < 60) return 'Just now';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min ago';
  final hours = (minutes / 60).round();
  if (hours < 24) return '$hours h ago';
  return formatDateTime(date);
}

/// "5 h 20 min" / "42 min" (never negative).
String formatDuration(Duration duration) {
  final totalMinutes = (duration.inMilliseconds / 60000).round().clamp(0, 1 << 31);
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '$minutes min';
  if (minutes == 0) return '$hours h';
  return '$hours h $minutes min';
}

/// "about 10 min" / "about 1.5 h"; null without a positive number of minutes.
String? formatEta(Object? minutes) {
  final value = toFiniteNumber(minutes);
  if (value == null || value <= 0) return null;
  if (value >= 90) return 'about ${jsNumber((value / 60 * 10).round() / 10)} h';
  return 'about ${value.round() < 1 ? 1 : value.round()} min';
}

/// `08:00:00` → `8:00 am`.
String clockTime(String? time) {
  if (time == null) return '';
  final parts = time.split(':');
  final hour = int.tryParse(parts[0]) ?? 0;
  final minute = parts.length > 1 ? parts[1] : '00';
  final suffix = hour >= 12 ? 'pm' : 'am';
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12:$minute$_beforeAmPm$suffix';
}

/// "Good morning" / "Good afternoon" / "Good evening" (`timeGreeting`).
String greeting([DateTime? now]) {
  final hour = (now ?? DateTime.now()).hour;
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

/// "1 page" / "3 pages" / "2.5 kgs" (counts print like JavaScript numbers).
String pluralize(num count, String one, [String? many]) => '${jsNumber(count)} ${count == 1 ? one : (many ?? '${one}s')}';

/// "Ananya" from "Ananya Rao".
String firstName(Object? fullName) => fullName is String ? fullName.trim().split(RegExp(r'\s+')).first : '';

/// Full name from its parts, then [fallback] (the username), then "Unknown".
String personName(Object? first, Object? last, [Object? fallback]) {
  final name = '${first is String ? first : ''} ${last is String ? last : ''}'.trim();
  if (name.isNotEmpty) return name;
  if (fallback is String && fallback.isNotEmpty) return fallback;
  return 'Unknown';
}

/// Non-empty address parts joined with ", " ("12 MG Road, Bengaluru").
String joinAddress(Iterable<Object?> parts) => parts.whereType<String>().map((part) => part.trim()).where((part) => part.isNotEmpty).join(', ');

/// Masks all but the last characters: `••••••1Z5`.
String? maskTail(Object? value, [int visible = 4]) {
  if (value is! String || value.isEmpty) return null;
  final clean = value.trim();
  if (clean.length <= visible) return clean;
  final hidden = clean.length - visible;
  return '${'•' * (hidden > 8 ? 8 : hidden)}${clean.substring(clean.length - visible)}';
}

/// The app's version, as `flutter build --build-name` (or pubspec's `version`) set it: Flutter passes it to Dart as
/// `FLUTTER_BUILD_NAME`. Empty in `flutter test`.
const appVersion = String.fromEnvironment('FLUTTER_BUILD_NAME');
const appBuildNumber = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
