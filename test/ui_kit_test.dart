import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/ui/ui.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: buildTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: ToastHost(child: Scaffold(body: ListView(children: [child]))),
      ),
    );

void main() {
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

  testWidgets('PbSwitch: the compact Material switch on Android, the iOS switch on iOS; both toggle with a tap', (tester) async {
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
    // 48 × 48: Android's minimum tap target (store checks); the painted switch inside stays compact.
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
}
