import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/script_json.dart';
import 'package:printbot/features/device/device_model.dart';
import 'package:printbot/ui/private_screen.dart';

void main() {
  test("a shop's name can't end the payment page's script or start a tag", () {
    final value = {'description': '</script><script src=//x.example/a.js></script> <!-- & "Quotes" ${String.fromCharCode(0x2028)}${String.fromCharCode(0x2029)}'};
    final json = scriptJson(value);
    expect(json, isNot(contains('<')));
    expect(json, isNot(contains('>')));
    expect(json, isNot(contains('&')));
    expect(json.codeUnits, isNot(contains(0x2028)));
    expect(json.codeUnits, isNot(contains(0x2029)));
    expect(jsonDecode(json), value, reason: 'it reads back as it was');
  });

  testWidgets('private screens turn screenshots off, and on again when the last one closes', (tester) async {
    final calls = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(deviceChannel, (call) async {
      calls.add([call.method, call.arguments]);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(deviceChannel, null));
    Widget page(int shown) => Column(children: [for (var i = 0; i < shown; i++) PrivateScreen(key: ValueKey(i), child: const SizedBox(height: 1))]);
    await tester.pumpWidget(page(1));
    await tester.pumpWidget(page(2));
    await tester.pumpWidget(page(1));
    expect(calls, [
      ['private', true],
    ]);
    await tester.pumpWidget(page(0));
    expect(calls.last, ['private', false]);
    expect(calls, hasLength(2));
  });
}
