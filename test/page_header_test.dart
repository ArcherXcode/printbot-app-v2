import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/ui/ui.dart';

/// Every page's header is the same two lines, with or without a back arrow, in the app's own type.
void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final file in ['400Regular', '500Medium', '600SemiBold', '700Bold']) {
      inter.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Inter_$file.ttf').readAsBytesSync())));
    }
    await inter.load();
  });

  Future<void> pump(WidgetTester tester, PageHeader header, {double textScale = 1}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 740)
      ..padding = const FakeViewPadding(top: 28)
      ..viewPadding = const FakeViewPadding(top: 28);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: Align(alignment: Alignment.topCenter, child: header))));
  }

  double sizeOf(WidgetTester tester, String text) => tester.widget<Text>(find.text(text)).style!.fontSize!;
  const tag = Pill(label: 'Refund in progress', tone: StatusTone.warning, ring: true);

  testWidgets('a pushed page and a tab: the same title size, title place and height', (tester) async {
    await pump(tester, const PageHeader(title: 'Payments', subtitle: 'What you paid, and any refunds.', back: false));
    final (size, height, top) = (sizeOf(tester, 'Payments'), tester.getSize(find.byType(PageHeader)).height, tester.getTopLeft(find.text('Payments')).dy);
    for (final header in [
      PageHeader(title: 'Notifications', subtitle: 'Order updates and alerts', onBack: () {}),
      PageHeader(title: 'Help and support', subtitle: 'Start a conversation, or check on one.', onBack: () {}),
      PageHeader(title: 'Refund policy', subtitle: 'Updated 29 October 2026 · 3 min read', onBack: () {}),
      PageHeader(title: '#E3533D', subtitle: 'Documents · Sharma Xerox & Prints and Stationery', tags: const [tag], onBack: () {}),
    ]) {
      await pump(tester, header);
      expect(sizeOf(tester, header.title), size, reason: header.title);
      expect(tester.getSize(find.byType(PageHeader)).height, height, reason: header.title);
      expect(tester.getTopLeft(find.text(header.title)).dy, top, reason: header.title);
    }
    // The tag stands beside the title it fits beside.
    expect(tester.getCenter(find.byType(Pill)).dy, moreOrLessEquals(tester.getCenter(find.text('#E3533D')).dy, epsilon: 2));

    await pump(tester, PageHeader(title: '', titleWidget: const NavTitle(title: 'PrintBot support', subtitle: 'PrintBot is helping you', tone: TileTone.legal), onBack: () {}));
    expect(sizeOf(tester, 'PrintBot support'), size);
    expect(tester.getSize(find.byType(PageHeader)).height, height);
  });

  testWidgets('Orders with its state and the bell: the tag beside the title, what is next under it', (tester) async {
    await pump(tester, const PageHeader(title: 'Orders', back: false, tags: [Pill(label: '1 order ready to collect', tone: StatusTone.success, ring: true)], subtitle: 'Show your pickup code at the counter.', actions: [SizedBox(width: 48, height: 48)]));
    expect(tester.getCenter(find.byType(Pill)).dy, moreOrLessEquals(tester.getCenter(find.text('Orders')).dy, epsilon: 2));
    expect(find.text('Show your pickup code at the counter.'), findsOneWidget);
  });

  testWidgets('a long title gets smaller, stays on one line, and its tag moves to the second', (tester) async {
    await pump(tester, const PageHeader(title: 'Payments', subtitle: 'x', back: false));
    final height = tester.getSize(find.byType(PageHeader)).height;
    const title = 'Shree Lakshmi Digital Printers and Stationery Mart';
    await pump(tester, PageHeader(title: title, subtitle: 'Bengaluru · @lakshmi', tags: const [Pill(label: 'Approved')], onBack: () {}));
    expect(tester.getSize(find.byType(PageHeader)).height, height);
    expect(sizeOf(tester, title), lessThan(22));
    expect(tester.getTopLeft(find.byType(Pill)).dy, greaterThan(tester.getCenter(find.text(title)).dy));
    expect(find.text('Bengaluru · @lakshmi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text may wrap instead of being cut', (tester) async {
    await pump(tester, PageHeader(title: 'Help and support', subtitle: 'Start a conversation, or check on one.', tags: const [tag], onBack: () {}), textScale: 2);
    expect(tester.widget<Text>(find.text('Help and support')).maxLines, 2);
    expect(tester.takeException(), isNull);
  });

  for (final hides in [true, false]) {
    testWidgets('the header and the search under it are one blue: no line between them (hiding ${hides ? 'on' : 'off'})', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 740)
        ..padding = const FakeViewPadding(top: 28)
        ..viewPadding = const FakeViewPadding(top: 28);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: HideBarsSettings(
          header: hides,
          tabBar: false,
          child: PbScreen(
            brandHeader: BrandHeader(title: 'Shops', subtitle: 'What are we printing today?', children: [SearchField(controller: TextEditingController(), placeholder: 'Search shops', onChanged: (_) {})]),
            children: const [SizedBox(height: 3000)],
          ),
        ),
      ));
      final room = tester.getRect(find.byType(HeaderRoom));
      expect(tester.widget<HeaderRoom>(find.byType(HeaderRoom)).brand, isTrue);
      expect(room.top, lessThan(tester.getRect(find.byType(PageHeader)).bottom), reason: 'the page starts behind the header');
      expect(tester.getRect(find.byType(PageHeaderBand)).top, room.bottom);
    });
  }
}
