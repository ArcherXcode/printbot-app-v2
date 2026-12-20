// Renders the auth frame offscreen with the real fonts, for checking its look without a device build.
// Run: flutter test --update-goldens test/goldens/auth_render_test.dart (writes test/goldens/*.png).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/public/welcome.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  testWidgets('getting started', (tester) async {
    await _font('Inter', ['assets/fonts/Inter_400Regular.ttf', 'assets/fonts/Inter_500Medium.ttf', 'assets/fonts/Inter_600SemiBold.ttf', 'assets/fonts/Inter_700Bold.ttf']);
    final home = Platform.environment['HOME']!;
    await _font('packages/flutter_lucide/lucide', ['$home/.pub-cache/hosted/pub.dev/flutter_lucide-1.68.0/lib/fonts/lucide.ttf']);
    await _font('monospace', ['/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf']);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    tester.view.padding = const FakeViewPadding(top: 136, bottom: 63);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [preferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(Brightness.light), home: const WelcomeScreen()),
    ));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('auth_welcome.png'));
  });
}
