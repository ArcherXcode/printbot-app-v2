import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/core/theme/tokens.dart';
import 'package:printbot/ui/ui.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: buildTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: ToastHost(child: Scaffold(body: ListView(children: [child]))),
      ),
    );

void main() {
  testWidgets('a loader is gone as soon as the content is there, and never pushes what is below it', (tester) async {
    Widget page(bool loading) => _app(Column(children: [
          SmoothSwitcher(child: loading ? const SkeletonRows(key: ValueKey('loading'), count: 6) : const SizedBox(key: ValueKey('content'), height: 40, child: Text('Loaded'))),
          const Text('Below'),
        ]));
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SkeletonRows), findsOneWidget);
    await tester.pumpWidget(page(false));
    final below = tester.getTopLeft(find.text('Below')).dy;
    for (var i = 0; i < 12; i++) {
      expect(find.byType(SkeletonRows), findsNothing);
      expect(find.text('Loaded'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Below')).dy, below);
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(tester.getTopLeft(find.text('Below')).dy, below);
    // And back again, before the first change has finished.
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(SkeletonRows), findsNothing);
    await tester.pumpAndSettle();
  });

  group('status wording (expoPrintbotApp lib/orders/status.ts)', () {
    test('customer and shop labels differ where Expo says so', () {
      expect(orderStatusLabel('PAID'), 'Waiting for the shop');
      expect(orderStatusLabel('PAID', Audience.vendor), 'New');
      expect(orderStatusLabel('REJECTED'), 'Cancelled');
      expect(orderStatusLabel('REJECTED', Audience.admin), 'Rejected');
      expect(orderStatusLabel('SOMETHING_NEW'), 'Something new');
      expect(orderStatusTone('READY'), StatusTone.success);
      expect(orderStatusTone('UNCOLLECTED'), StatusTone.warning);
      expect(trackerStep('PRINTING'), 3);
      expect(trackerStep('UNCOLLECTED'), 4);
      expect(trackerStep('REFUNDED'), 0);
    });

    test('initials like the Expo Avatar', () {
      expect(initialsOf('Sharma Xerox & Prints'), 'SX');
      expect(initialsOf('Ananya'), 'AN');
      expect(initialsOf(''), 'P');
    });

    test('service tiles', () {
      expect(serviceInfo('PASSPORT_PHOTOS').label, 'Photos');
      expect(serviceInfo('LEGAL_DOCUMENTS').tone, TileTone.legal);
      expect(serviceInfo('UNKNOWN').label, 'Print');
    });
  });

  testWidgets('rows, buttons, chips and fields are separate accessibility items', (tester) async {
    final handle = tester.ensureSemantics();
    var tapped = '';
    final field = TextEditingController();
    addTearDown(field.dispose);
    await tester.pumpWidget(_app(Column(children: [
      const PbBanner(text: 'Enter your email.', tone: BannerTone.danger),
      PbTextField(label: 'Email', controller: field, placeholder: 'you@example.com'),
      ListSection(header: 'Security', children: [
        ListRow(title: 'Change password', onPressed: () => tapped = 'password'),
        const ListRow(title: 'Two-step verification', value: 'Off'),
      ]),
      PbButton(label: 'Sign in', onPressed: () => tapped = 'button'),
      BrandChip(label: 'Choose your location', onPressed: () => tapped = 'chip'),
    ])));
    await tester.pumpAndSettle();

    tester.semantics.tap(find.semantics.byLabel('Change password'));
    expect(tapped, 'password');
    tester.semantics.tap(find.semantics.byLabel('Choose your location'));
    expect(tapped, 'chip');
    expect(find.semantics.byLabel('Sign in'), findsOne);
    final email = tester.getSemantics(find.byType(TextField));
    expect('${email.label} ${email.hint}', isNot(contains('Enter your email.')));
    handle.dispose();
  });

  testWidgets('toasts show, then leave on their own', (tester) async {
    await tester.pumpWidget(_app(const SizedBox()));
    Toasts.success('Rating sent', description: 'It helps other customers choose a shop.');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Rating sent'), findsOne);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Rating sent'), findsNothing);
  });

  testWidgets('the success check plays and settles; with Reduce Motion it is drawn at once', (tester) async {
    await tester.pumpWidget(_app(const SuccessCheck()));
    await tester.pumpAndSettle();
    expect(find.byType(SuccessCheck), findsOne);
    // A new check with Reduce Motion: fully drawn on the first frame (nothing left to animate).
    await tester.pumpWidget(_app(const SuccessCheck(key: ValueKey('reduced')), reduceMotion: true));
    await tester.pump();
    final state = tester.state(find.byKey(const ValueKey('reduced')));
    expect(state, isNotNull);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('a shake runs when its trigger changes and ends where it started', (tester) async {
    Widget shaking(int trigger) => _app(Shake(trigger: trigger, child: const Text('code')));
    await tester.pumpWidget(shaking(0));
    final start = tester.getTopLeft(find.text('code'));
    await tester.pumpWidget(shaking(1));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(find.text('code')), isNot(start));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('code')), start);
  });

  testWidgets('the segmented control reports the chosen value', (tester) async {
    var value = 'all';
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) => _app(SegmentedControl<String>(
        segments: const [Segment('all', 'All'), Segment('active', 'In progress', count: 3), Segment('past', 'Past', count: 8)],
        value: value,
        onChanged: (next) => setState(() => value = next),
      )),
    ));
    await tester.tap(find.textContaining('Past'));
    await tester.pumpAndSettle();
    expect(value, 'past');
  });

  testWidgets('a value that is not a segment selects none: the thumb fades out', (tester) async {
    Widget control(String value) => _app(SegmentedControl<String>(
          segments: const [Segment('all', 'All'), Segment('active', 'Active'), Segment('collected', 'Collected')],
          value: value,
          onChanged: (_) {},
        ));
    double thumbOpacity() => tester.widget<AnimatedOpacity>(find.descendant(of: find.byType(SegmentedControl<String>), matching: find.byType(AnimatedOpacity))).opacity;
    await tester.pumpWidget(control('active'));
    await tester.pumpAndSettle();
    expect(thumbOpacity(), 1);
    await tester.pumpWidget(control('uncollected'));
    await tester.pumpAndSettle();
    expect(thumbOpacity(), 0);
  });

  testWidgets('swipe actions open past 48 pt, run their action and close; screen readers get them as actions', (tester) async {
    final handle = tester.ensureSemantics();
    var approved = 0;
    await tester.pumpWidget(_app(ListSection(children: [
      SwipeActions(
        actions: [SwipeAction(label: 'Approve', tone: SwipeTone.success, onPressed: () => approved++)],
        child: const ListRow(title: 'Sharma Xerox'),
      ),
    ])));
    expect(find.text('Approve'), findsNothing, reason: 'the actions are drawn only while the row is moved');

    // A short drag (under 48 pt once halved by the friction) springs back.
    await tester.drag(find.text('Sharma Xerox'), const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(find.text('Approve'), findsNothing);

    // A long one stays open.
    await tester.drag(find.text('Sharma Xerox'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Approve'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(approved, 1);
    expect(find.text('Approve'), findsNothing, reason: 'tapping an action closes the row');

    // The same action without swiping.
    final node = tester.getSemantics(find.byType(SwipeActions));
    expect(node.getSemanticsData().customSemanticsActionIds, isNotEmpty);
    handle.dispose();
  });

  testWidgets('a sheet that asks before closing calls onClose for Cancel and Back, and closes only when told', (tester) async {
    var asked = 0;
    late BuildContext pageContext;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(builder: (context) {
        pageContext = context;
        return const Scaffold(body: SizedBox());
      }),
    ));
    final closed = showPbSheet<void>(
      pageContext,
      title: 'New offer',
      onClose: (sheetContext) {
        asked++;
        if (asked == 2) Navigator.of(sheetContext).pop();
      },
      builder: (_) => const Text('Form'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Form'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('Form'), findsOneWidget, reason: 'it stays until onClose closes it');

    // Dragging it down does nothing: a sheet that asks first can't be dragged away.
    await tester.drag(find.text('Form'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Form'), findsOneWidget);

    // Back goes through onClose too; this time it closes.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(asked, 2);
    expect(find.text('Form'), findsNothing);
    await closed;
  });

  testWidgets('the sheet title is centred on the sheet, whatever the side buttons', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(builder: (context) {
        pageContext = context;
        return const Scaffold(body: SizedBox());
      }),
    ));
    showPbSheet<void>(pageContext, title: 'Location', builder: (_) => const Text('Body'));
    await tester.pumpAndSettle();
    final sheetCentre = tester.getCenter(find.byType(PbSheet)).dx;
    expect(tester.getCenter(find.text('Location')).dx, moreOrLessEquals(sheetCentre, epsilon: 1));
    expect(tester.getTopLeft(find.text('Cancel')).dx, lessThan(tester.getTopLeft(find.text('Location')).dx));
  });

  testWidgets('alert buttons sit side by side at the right, sized to their labels', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(builder: (context) {
        pageContext = context;
        return const Scaffold(body: SizedBox());
      }),
    ));
    final answer = confirmAction(pageContext, title: 'Sign out?', message: 'You can sign back in any time.', confirmLabel: 'Sign out', destructive: true);
    await tester.pumpAndSettle();
    final cancel = tester.getRect(find.text('Cancel'));
    final confirm = tester.getRect(find.text('Sign out'));
    expect(cancel.center.dy, moreOrLessEquals(confirm.center.dy, epsilon: 0.5), reason: 'one row');
    expect(cancel.right, lessThan(confirm.left), reason: 'Cancel first, then the confirm button');
    final card = tester.getRect(find.text('You can sign back in any time.'));
    expect(confirm.right, greaterThan(card.center.dx), reason: 'at the right of the card');
    expect(confirm.right - cancel.left, lessThan(card.width), reason: 'not stretched across the card');
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('PbSwitch: the painted Material switch on Android, the iOS switch on iOS; both toggle with a tap', (tester) async {
    Future<bool> toggles() async {
      var value = false;
      await tester.pumpWidget(StatefulBuilder(
        builder: (context, setState) => _app(Align(alignment: Alignment.centerLeft, child: PbSwitch(value: value, semanticLabel: 'Open for orders', onChanged: (next) => setState(() => value = next)))),
      ));
      await tester.tap(find.byType(PbSwitch));
      await tester.pumpAndSettle();
      return value;
    }

    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await toggles(), isTrue);
    expect(find.byType(Switch), findsNothing);
    // 48 × 48: Android's minimum tap target (store checks); the painted 40 × 24 switch sits at its right edge.
    expect(tester.getSize(find.descendant(of: find.byType(PbSwitch), matching: find.byType(CustomPaint)).first), const Size(48, 48));

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await toggles(), isTrue);
    expect(find.byType(Switch), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a disabled button fades its fill and label separately (RN per-view opacity)', (tester) async {
    await tester.pumpWidget(_app(const PbButton(label: 'Continue', onPressed: null)));
    final label = tester.widget<Text>(find.text('Continue'));
    expect(label.style!.color!.a, moreOrLessEquals(0.4, epsilon: 0.01));
    expect(find.descendant(of: find.byType(PbButton), matching: find.byWidgetPredicate((w) => w is AnimatedOpacity && w.opacity < 1)), findsNothing);
  });
  group('list rows line up', () {
    // The test font draws every glyph as a square as wide as the font size, so the window is wide enough for the
    // titles to fit on one line as they do in Inter: the card spans 16…784, rows end their content 16 dp inside it.
    Widget rows({bool on = true, double textScale = 1}) => MaterialApp(
          theme: buildTheme(Brightness.light),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(800, 1200), textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SizedBox(
                width: 800,
                child: ListView(children: [
                  ListSection(children: [
                    ListRow(key: const ValueKey('location'), icon: LucideIcons.map_pin, iconTone: TileTone.brand, title: 'Location', value: 'Noida', onPressed: () {}),
                    ListRow(
                      key: const ValueKey('notifications'),
                      icon: LucideIcons.bell,
                      iconTone: TileTone.brand,
                      title: 'Notifications',
                      trailing: PbSwitch(value: on, semanticLabel: 'Notifications', onChanged: (_) {}),
                    ),
                    ListRow(key: const ValueKey('password'), icon: LucideIcons.key_round, iconTone: TileTone.success, title: 'Change password', onPressed: () {}),
                    ListRow(key: const ValueKey('two-step'), icon: LucideIcons.shield_check, iconTone: TileTone.success, title: 'Two-step verification', value: 'Off', onPressed: () {}),
                    ListRow(key: const ValueKey('version'), icon: LucideIcons.smartphone, iconTone: TileTone.neutral, title: 'App version', value: '1.0.3'),
                    ListRow(
                      key: const ValueKey('long'),
                      icon: LucideIcons.map_pin,
                      iconTone: TileTone.brand,
                      title: 'Pickup point',
                      value: 'Shop 4, Ground Floor, Sector 18 Market, near the metro station, Noida, Uttar Pradesh 201301',
                      onPressed: () {},
                    ),
                    ListRow(key: const ValueKey('offers'), icon: LucideIcons.ticket, iconTone: TileTone.success, title: 'Offers', subtitle: 'Discounts for your customers', value: '2 running', onPressed: () {}),
                    ListRow(
                      key: const ValueKey('devices'),
                      icon: LucideIcons.lock,
                      iconTone: TileTone.success,
                      title: 'Secure devices',
                      subtitle: "For legal documents, end-to-end encrypted. This phone isn't set up yet, so set it up before you start.",
                      onPressed: () {},
                    ),
                  ]),
                ]),
              ),
            ),
          ),
        );

    Rect boxOf(WidgetTester tester, Finder finder) => tester.getRect(finder);
    Finder inRow(String key, Finder matching) => find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

    testWidgets('chevrons, switches and values end at the same right edge', (tester) async {
      await tester.pumpWidget(rows());
      // 800 dp wide, the design's 12 dp gutter, then the rows' 16 dp side padding.
      const edge = 788.0 - 16;
      for (final key in ['location', 'password', 'two-step', 'long', 'devices']) {
        expect(boxOf(tester, inRow(key, find.byType(RowChevron))).right, edge, reason: '$key chevron');
      }
      // The switch paints its track flush with the right of its 48 dp tap target.
      expect(boxOf(tester, inRow('notifications', find.byType(PbSwitch))).right, edge);
      expect(boxOf(tester, find.text('1.0.3')).right, edge, reason: 'a value without a chevron ends there too');
      // A value with a chevron sits 8 dp before it, whatever its length.
      expect(boxOf(tester, find.text('Noida')).right, edge - RowChevron.width - 8);
      expect(boxOf(tester, find.text('Off')).right, edge - RowChevron.width - 8);
    });

    testWidgets('the title wins: the value takes what is left, then is cut short', (tester) async {
      await tester.pumpWidget(rows());
      final oneLine = boxOf(tester, find.text('Location')).height;
      expect(boxOf(tester, find.text('Two-step verification')).height, oneLine, reason: 'a short value leaves the title on one line');
      expect(boxOf(tester, find.text('Pickup point')).height, oneLine, reason: 'a long value gives way before the title wraps');
      final long = tester.renderObject<RenderParagraph>(find.text('Shop 4, Ground Floor, Sector 18 Market, near the metro station, Noida, Uttar Pradesh 201301'));
      expect(long.didExceedMaxLines, isTrue, reason: 'the long value is ellipsized');
      expect(boxOf(tester, find.text('Pickup point')).right, lessThan(boxOf(tester, find.text('Shop 4, Ground Floor, Sector 18 Market, near the metro station, Noida, Uttar Pradesh 201301')).left));
    });

    testWidgets('one height for one-line rows; icons centred on one line, on the first line of taller rows', (tester) async {
      await tester.pumpWidget(rows(on: false));
      final heights = {for (final key in ['location', 'notifications', 'password', 'two-step', 'version']) key: boxOf(tester, find.byKey(ValueKey(key))).height};
      // 56 dp each (a separator adds 0.6 to all but the last row of the section).
      for (final height in heights.values) {
        expect(height, moreOrLessEquals(56.6, epsilon: 0.001), reason: '$heights');
      }
      for (final key in ['location', 'notifications', 'two-step']) {
        final row = boxOf(tester, find.byKey(ValueKey(key)));
        final tile = boxOf(tester, inRow(key, find.byType(IconTile)));
        expect(tile.center.dy, moreOrLessEquals(row.top + 28, epsilon: 0.01), reason: '$key icon centred');
      }
      final devices = boxOf(tester, find.byKey(const ValueKey('devices')));
      final title = boxOf(tester, find.text('Secure devices'));
      final tile = boxOf(tester, inRow('devices', find.byType(IconTile)));
      expect(devices.height, greaterThan(70));
      expect(tile.top, lessThan(title.bottom), reason: 'the icon stays level with the first line');
      expect((tile.center.dy - title.center.dy).abs(), lessThan(5));
      // Separators start where the text does.
      final separator = find.descendant(of: find.byKey(const ValueKey('location')), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == Palette.light.border));
      expect(boxOf(tester, separator).left, boxOf(tester, find.text('Location')).left);
    });

    testWidgets('at 200% text the rows still fit and keep their right edge', (tester) async {
      await tester.pumpWidget(rows(textScale: 2));
      expect(tester.takeException(), isNull);
      // 800 dp wide, the design's 12 dp gutter, then the rows' 16 dp side padding.
      const edge = 788.0 - 16;
      expect(boxOf(tester, inRow('location', find.byType(RowChevron))).right, edge);
      expect(boxOf(tester, inRow('notifications', find.byType(PbSwitch))).right, edge);
      expect(boxOf(tester, find.text('1.0.3')).right, edge);
      final row = boxOf(tester, find.byKey(const ValueKey('location')));
      final title = boxOf(tester, find.text('Location'));
      final tile = boxOf(tester, inRow('location', find.byType(IconTile)));
      expect((tile.center.dy - title.center.dy).abs(), lessThan(1), reason: 'the icon follows the larger first line');
      expect(row.height, greaterThan(56));
      // A subtitle doesn't claim width against the value: it wraps, and the short value stays on one line.
      expect(tester.renderObject<RenderParagraph>(find.text('2 running')).size.height, boxOf(tester, find.text('Location')).height);
    });
  });
}
