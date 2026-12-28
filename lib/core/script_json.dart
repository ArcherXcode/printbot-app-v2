import 'dart:convert';

final _unsafe = RegExp('[<>&${String.fromCharCode(0x2028)}${String.fromCharCode(0x2029)}]');

/// JSON for a `<script>` block of a page built here. What people wrote (a shop's name, a file's name) can't end the
/// block or start a tag: the characters HTML and old JavaScript react to are written as escapes, which JSON reads back.
String scriptJson(Object? value) =>
    jsonEncode(value).replaceAllMapped(_unsafe, (m) => '\\u${m[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}');
