import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/print/printer.dart';
import 'package:printbot/screens/vendor/labels/label.dart';
import 'package:printbot/screens/vendor/labels/label_printing.dart';

Json _order([Json changes = const {}]) => {
      'id': 'a1b2c3d4-0000-4000-8000-0000000e6488',
      'status': 'READY',
      'pickup_otp': '048213',
      'pickup_closes_at': '2027-01-03T06:30:00.000Z',
      'customer': {'first_name': ' Ananya ', 'last_name': 'Rao'},
      'items': [<String, dynamic>{}, <String, dynamic>{}],
      'stationery_items': [
        {'name': 'Blue pen', 'quantity': 2},
      ],
      ...changes,
    };

/// How much of each row of the label is ink, from top to bottom.
Future<List<double>> _rows(LabelContent label, LabelSettings settings) async {
  final image = await labelImage(label, settings);
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  return [
    for (var y = 0; y < image.height; y++)
      [for (var x = 0; x < image.width; x++) if (data.getUint8((y * image.width + x) * 4) < 128) 1].length / image.width,
  ];
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final loader = FontLoader('Inter');
    for (final name in ['400Regular', '500Medium', '600SemiBold', '700Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Inter_$name.ttf'));
    }
    await loader.load();
  });

  group('what goes on a pickup label', () {
    test('the code, the number, the first name only, the contents and the last day', () {
      final label = LabelContent.of(_order())!;
      expect(label.code, '048213');
      expect(label.ref, '#0E6488');
      expect(label.customer, 'Ananya');
      expect(label.contents, '2 files · Blue pen × 2');
      expect(label.collectBy, '3 Jan');
      expect(spacedCode(label.code), '048 213');
    });

    test('none without a code, or once the order is not ready', () {
      expect(LabelContent.of(_order({'pickup_otp': null})), isNull);
      expect(LabelContent.of(_order({'status': 'COMPLETED'})), isNull);
      expect(LabelContent.of(_order({'status': 'PRINTING'})), isNull);
    });

    test('stationery only, one file, no name, no last day', () {
      expect(LabelContent.of(_order({'items': <Json>[]}))!.contents, 'Blue pen × 2');
      expect(LabelContent.of(_order({'items': [<String, dynamic>{}], 'stationery_items': <Json>[]}))!.contents, '1 file');
      expect(LabelContent.of(_order({'customer': null}))!.customer, 'Customer');
      expect(LabelContent.of(_order({'pickup_closes_at': null}))!.collectBy, isNull);
    });

    test('ready orders whose package has no sticker yet', () {
      expect(
        ordersWithoutLabel([
          {'id': 'a', 'pickup_otp': '111111'},
          {'id': 'b', 'pickup_otp': '222222', 'label_printed_at': '2027-01-01T10:00:00.000Z'},
          {'id': 'c', 'pickup_otp': null},
        ]),
        ['a'],
      );
    });
  });

  test('the settings: the defaults, and what the server answers; the printer name of the computer is kept', () {
    final fresh = LabelSettings.fromJson(const {});
    expect((fresh.enabled, fresh.widthMm, fresh.heightMm, fresh.afterReady, fresh.printer), (false, 50, 25, true, null));
    final saved = LabelSettings.fromJson(const {'enabled': true, 'width_mm': 62, 'height_mm': 29, 'after_ready': false, 'printer': 'QL-820NWB'});
    expect(saved.copyWith(widthMm: 58, heightMm: 40).toJson(), {'enabled': true, 'width_mm': 58.0, 'height_mm': 40.0, 'after_ready': false, 'printer': 'QL-820NWB'});
  });

  const long = LabelContent(ref: '#A1B2C3', code: '482913', customer: 'Venkatanarasimharajuvaripeta', contents: '12 files · Spiral notebook, 200 pages × 3 · Blue pen × 10', collectBy: '28 Jan');
  for (final (width, height) in const [(50.0, 25.0), (25.0, 15.0), (58.0, 40.0), (100.0, 150.0), (25.0, 300.0)]) {
    for (final label in const [LabelContent.sample, long]) {
      testWidgets('${width.round()} × ${height.round()} mm, ${label == long ? 'long names' : 'the sample'}: drawn at its real size with clear edges', (tester) async {
        await tester.runAsync(() async {
          final settings = LabelSettings(widthMm: width, heightMm: height);
          final dpi = width * height > 6000 ? 300 : 600;
          final image = await labelImage(label, settings);
          expect((image.width, image.height), ((width / 25.4 * dpi).round(), (height / 25.4 * dpi).round()));
          final rows = await _rows(label, settings);
          // Nothing touches the edge, where label printers don't print.
          final edge = (1.0 / 25.4 * dpi).floor();
          expect(rows.take(edge).every((ink) => ink == 0), isTrue);
          expect(rows.skip(rows.length - edge).every((ink) => ink == 0), isTrue);
          // The line under the number, and the code under it.
          expect(rows.where((ink) => ink > 0.85), isNotEmpty);
          expect(rows.where((ink) => ink > 0.1).length, greaterThan(rows.length * (height > width ? 0.01 : 0.2)));
        });
      });
    }
  }

  testWidgets('the PDF has a page per label, each exactly the size of the label', (tester) async {
    await tester.runAsync(() async {
      final pdf = await labelsPdf(const [LabelContent.sample, long], const LabelSettings(widthMm: 62, heightMm: 29));
      final text = latin1.decode(pdf);
      final boxes = RegExp(r'/MediaBox\s*\[\s*0 0 ([\d.]+) ([\d.]+)').allMatches(text).toList();
      expect(boxes, hasLength(2));
      for (final box in boxes) {
        expect(double.parse(box[1]!), closeTo(62 / 25.4 * 72, 0.1));
        expect(double.parse(box[2]!), closeTo(29 / 25.4 * 72, 0.1));
      }
    });
  });

  testWidgets("a test label goes to Android's print screen with its paper size; a phone that can't print says so", (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    MethodCall? asked;
    messenger.setMockMethodCallHandler(printChannel, (call) async {
      asked = call;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(printChannel, null));
    await tester.runAsync(() => printTestLabel(const LabelSettings()));
    expect(asked?.method, 'print');
    final arguments = asked!.arguments as Map;
    // 50 × 25 mm in thousandths of an inch.
    expect((arguments['width'], arguments['height'], arguments['pages']), (1969, 984, 1));
    expect(latin1.decode((arguments['pdf'] as Uint8List).sublist(0, 5)), '%PDF-');
  });
}
