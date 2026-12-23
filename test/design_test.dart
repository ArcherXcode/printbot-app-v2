import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/design/design_file.dart';
import 'package:printbot/core/design/design_runtime.dart';
import 'package:printbot/core/design/trusted_keys.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/core/theme/tokens.dart';
import 'package:printbot/features/auth/google_widgets.dart';
import 'package:printbot/screens/shell.dart' show PbTabBar, TabSpec;
import 'package:printbot/ui/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/design_fakes.dart';

/// Design files (docs/design-files.md; the server's contract is the backend's docs/design-files.md): the built-in
/// design is the app as it ships, value for value; a file is verified (key, signature, schema, version, target, values)
/// before anything of it is used; the runtime keeps, fetches and applies files by the contract's rules, with the crash
/// guard; the themed widgets draw what a file says, and the touch targets stay out of its reach.
void main() {
  late TestSigner signer;
  late TestSigner stranger;

  setUpAll(() async {
    signer = await TestSigner.fromSeed(7);
    stranger = await TestSigner.fromSeed(9);
  });

  group('the built-in design', () {
    test("is the server's built-in design, value for value", () {
      expect(PbDesign.builtIn.toJson(), equals(builtInDesignJson()));
      expect(PbDesign.builtIn.isBuiltIn, isTrue);
      expect(PbDesign.builtIn.label, 'built-in');
    });

    test("is today's tokens: palettes, service colours, radii, spacing, type, components, sections", () {
      final d = PbDesign.builtIn;
      expect(identical(d.light, Palette.light) && identical(d.dark, Palette.dark), isTrue);
      expect(identical(d.services, servicePalettes), isTrue);
      // The voltrack layout language (reactPrintbotDashboard docs/design-system.md §0): 8 dp controls and icon tiles, 12 dp
      // cards and tickets, a 12 dp gutter that the gaps equal.
      expect([d.radii.control, d.radii.tile, d.radii.panel, d.radii.card, d.radii.sheet, d.radii.ticket, d.radii.hero], [8, 8, 12, 12, 20, 12, 28]);
      expect([d.spacing.gutter, d.spacing.screenTop, d.spacing.sectionGap, d.spacing.stackGap], [12, 12, 12, 12]);
      // The type scale as tokens.dart wrote it before (`_s(family, weight, size, lineHeight, letterSpacing)`), but for the
      // page title (`title3`, 18/24) and the KPI figures (`kpi`, 24/30 600) of the voltrack language.
      TextStyle s(String family, FontWeight weight, double size, double lineHeight, [double letterSpacing = 0]) =>
          TextStyle(fontFamily: family, fontWeight: weight, fontSize: size, height: lineHeight / size, letterSpacing: letterSpacing);
      final before = {
        TextVariant.largeTitle: s('Inter', FontWeight.w700, 34, 41, -0.6),
        TextVariant.brandHeadline: s('Inter', FontWeight.w700, 26, 32, -0.4),
        TextVariant.title1: s('Inter', FontWeight.w700, 28, 34, -0.4),
        TextVariant.title2: s('Inter', FontWeight.w700, 22, 28, -0.3),
        TextVariant.title3: s('Inter', FontWeight.w600, 18, 24, -0.3),
        TextVariant.headline: s('Inter', FontWeight.w600, 17, 22, -0.1),
        TextVariant.body: s('Inter', FontWeight.w400, 16, 22),
        TextVariant.bodyStrong: s('Inter', FontWeight.w500, 16, 22),
        TextVariant.callout: s('Inter', FontWeight.w400, 15, 20),
        TextVariant.calloutStrong: s('Inter', FontWeight.w600, 15, 20),
        TextVariant.subhead: s('Inter', FontWeight.w400, 14, 19),
        TextVariant.subheadStrong: s('Inter', FontWeight.w500, 14, 19),
        TextVariant.footnote: s('Inter', FontWeight.w400, 13, 18),
        TextVariant.footnoteStrong: s('Inter', FontWeight.w500, 13, 18),
        TextVariant.caption: s('Inter', FontWeight.w500, 12, 16),
        TextVariant.captionStrong: s('Inter', FontWeight.w600, 12, 16),
        TextVariant.mono: s('monospace', FontWeight.w400, 13, 18),
        TextVariant.monoStrong: s('monospace', FontWeight.w600, 15, 20),
        TextVariant.kpi: s('Inter', FontWeight.w600, 24, 30, -0.3),
        TextVariant.code: s('monospace', FontWeight.w700, 38, 44, 4.5),
      };
      for (final v in TextVariant.values) {
        expect(d.typeScale[v], before[v], reason: v.name);
      }
      expect(d.button, const ButtonTokens(heightSm: 32, heightMd: 44, heightLg: 48, paddingSm: 12, paddingMd: 16, paddingLg: 20, labelWeight: 600, shape: ButtonShape.rounded));
      expect(d.card, const CardTokens(padding: 16, style: CardStyle.raised));
      // Inputs and chips at 48 dp since the schema's floor became the touch target (the fields always drew 48 dp; chips
      // were drawn 44 dp in a 48 dp tap area).
      expect(d.input, const InputTokens(minHeight: 48, paddingX: 12, focusRingWidth: 2));
      expect(d.chip, const ChipTokens(minHeight: 48, paddingX: 16, borderWidth: 1, shape: ChipShape.pill, selectedStyle: ChipSelectedStyle.tinted));
      expect(d.listRow, const ListRowTokens(minHeight: 48, leadingMinHeight: 56, paddingX: 16));
      expect(d.navBar, const NavBarTokens(height: 64, iconSize: 24, labelSize: 12, labelWeight: 500, selectedColor: NavSelectedColor.link));
      expect(DesignSection.values.every(d.shows), isTrue);
    });

    test('reads back from its own file unchanged', () {
      final parsed = PbDesign.fromJson(builtInDesignJson(), version: 1, versionId: 'v1');
      expect(parsed.toJson(), PbDesign.builtIn.toJson());
      expect(parsed.typeScale, PbDesign.builtIn.typeScale);
      expect(parsed.radii, PbDesign.builtIn.radii);
      for (final t in paletteTokens) {
        expect(t.read(parsed.light), t.read(Palette.light), reason: 'light ${t.name}');
        expect(t.read(parsed.dark), t.read(Palette.dark), reason: 'dark ${t.name}');
      }
    });

    test("every token, range and choice is the server's schema (docs/design-files.schema.json)", () {
      final schema = (jsonDecode(File('test/fixtures/design-files.schema.json').readAsStringSync()) as Map).cast<String, Object?>();
      Map<String, Object?> node(String path) {
        Object? at = schema;
        for (final part in path.split('.')) {
          at = ((at as Map)['properties'] as Map)[part];
        }
        return (at as Map).cast<String, Object?>();
      }

      for (final entry in designNumbers.entries) {
        final n = node(entry.key);
        final r = entry.value;
        if (r.options.isNotEmpty) {
          expect(n['enum'], r.options, reason: entry.key);
        } else {
          expect([n['minimum'], n['maximum'], n['multipleOf'] ?? 1], [r.min, r.max, r.step], reason: entry.key);
        }
      }
      for (final entry in designChoices.entries) {
        expect(node(entry.key)['enum'], entry.value, reason: entry.key);
      }
      final defs = (schema[r'$defs'] as Map).cast<String, Object?>();
      final palette = (defs['palette'] as Map).cast<String, Object?>();
      expect(palette['required'], [for (final t in paletteTokens) t.name]);
      for (final t in paletteTokens) {
        expect(((palette['properties'] as Map)[t.name] as Map)[r'$ref'], t.alpha ? r'#/$defs/color_alpha' : r'#/$defs/color', reason: t.name);
      }
      expect((defs['service_palette'] as Map)['required'], [for (final k in ServiceKey.values) k.name]);
      expect(node('sections')['required'], [for (final s in DesignSection.values) s.key]);
      final scale = node('typography.scale');
      expect(scale['required'], [for (final v in TextVariant.values) v.name]);
      for (final v in TextVariant.values) {
        final size = ((((scale['properties'] as Map)[v.name] as Map)['properties'] as Map)['size'] as Map);
        expect([size['minimum'], size['maximum']], [typeSizeRanges[v]!.$1, typeSizeRanges[v]!.$2], reason: v.name);
      }
      expect(designSchemaVersions, [(schema['properties'] as Map)['schema_version']['const']]);
    });
  });

  group('verifying a file', () {
    DesignVerifier verifier({String appVersion = '1.0.6', String platform = 'android', Map<String, String>? keys}) =>
        DesignVerifier(trustedKeys: keys ?? signer.trusted, platform: platform, appVersion: appVersion);

    test('a file signed with a trusted key, for this app, with every value in range: its design', () async {
      final file = await signer.publish(tealDesignJson(), version: 7, minAppVersion: '1.0.6', maxAppVersion: '1.9.0');
      final check = await verifier().verify(file);
      expect(check.ok, isTrue, reason: '$check');
      expect(check.design!.version, 7);
      expect(check.design!.versionId, file.versionId);
      expect(hexOf(check.design!.light.accent), '#0B6E66');
      expect(check.design!.radii.card, 28);
      expect(check.design!.button.shape, ButtonShape.pill);
      // `published_at` and the target are in the signed document but aren't tokens: ignored.
      expect(check.design!.toJson(), tealDesignJson());
    });

    test('every trusted key id is the first 8 bytes of SHA-256 of its 32-byte public key, as the server names keys', () {
      for (final entry in {...productionDesignKeys, ...debugDesignKeys}.entries) {
        final key = base64.decode(entry.value);
        expect(key, hasLength(32), reason: entry.key);
        expect(sha256.convert(key).toString().substring(0, 16), entry.key);
      }
    });

    test("1. a key this build doesn't trust: discarded before anything else", () async {
      final file = await stranger.publish(tealDesignJson());
      expect((await verifier().verify(file)).problem, DesignProblem.unknownKey);
      // Release builds trust exactly the production key; debug builds trust it and the local test key.
      expect(productionDesignKeys, {'d3fe02bc9baf5afd': '5J4OVm4d5hK3RmSrBDlZTRf3+MWOcbA61TxL+QkNm/A='});
      expect(trustedDesignKeys, {...productionDesignKeys, ...debugDesignKeys}, reason: 'tests run as a debug build');
      expect(debugDesignKeys.keys, isNot(contains('d3fe02bc9baf5afd')));
    });

    test('2. signed by another key under a trusted key id: bad signature', () async {
      final file = await stranger.publish(tealDesignJson(), keyId: signer.keyId);
      expect((await verifier().verify(file)).problem, DesignProblem.badSignature);
    });

    test('2. a tampered payload (one value changed after signing): bad signature', () async {
      final file = await signer.publish(tealDesignJson());
      final text = utf8.decode(base64.decode(file.payload)).replaceFirst('"card":28', '"card":12');
      expect(text, contains('"card":12'));
      final tampered = DesignEnvelope(version: file.version, versionId: file.versionId, schemaVersion: 1, keyId: file.keyId, payload: base64.encode(utf8.encode(text)), signature: file.signature);
      expect((await verifier().verify(tampered)).problem, DesignProblem.badSignature);
      // Re-encoding the same JSON differently (spacing) is also a different payload: the app never re-serialises.
      final spaced = utf8.encode(const JsonEncoder.withIndent(' ').convert(jsonDecode(utf8.decode(base64.decode(file.payload)))));
      final respaced = DesignEnvelope(version: file.version, versionId: file.versionId, schemaVersion: 1, keyId: file.keyId, payload: base64.encode(spaced), signature: file.signature);
      expect((await verifier().verify(respaced)).problem, DesignProblem.badSignature);
    });

    test('2. a signature or payload that isn\'t base64 of the right size: bad encoding', () async {
      final file = await signer.publish(tealDesignJson());
      DesignEnvelope edit({String? payload, String? signature}) =>
          DesignEnvelope(version: file.version, versionId: file.versionId, schemaVersion: 1, keyId: file.keyId, payload: payload ?? file.payload, signature: signature ?? file.signature);
      expect((await verifier().verify(edit(signature: base64.encode(Uint8List(63))))).problem, DesignProblem.badEncoding);
      expect((await verifier().verify(edit(signature: 'not base64!'))).problem, DesignProblem.badEncoding);
      expect((await verifier().verify(edit(payload: '%%%'))).problem, DesignProblem.badEncoding);
      expect((await verifier(keys: {signer.keyId: base64.encode(Uint8List(31))}).verify(file)).problem, DesignProblem.badEncoding);
    });

    test('3. signed bytes that aren\'t a JSON object: bad JSON', () async {
      for (final text in ['not json', '[1,2]', '"x"']) {
        final bytes = utf8.encode(text);
        final file = DesignEnvelope(version: 7, versionId: 'v7', schemaVersion: 1, keyId: signer.keyId, payload: base64.encode(bytes), signature: await signer.signBytes(bytes));
        expect((await verifier().verify(file)).problem, DesignProblem.badJson, reason: text);
      }
    });

    test('3. a schema version this build does not read: wrong schema', () async {
      final file = await signer.publish(withValue(tealDesignJson(), 'schema_version', 2));
      expect((await verifier().verify(file)).problem, DesignProblem.wrongSchema);
    });

    test("3. a version or version id that isn't the envelope's: version mismatch", () async {
      final a = await signer.publish(tealDesignJson(), version: 7, doc: (doc) => doc['version'] = 8);
      expect((await verifier().verify(a)).problem, DesignProblem.versionMismatch);
      final b = await signer.publish(tealDesignJson(), version: 7, doc: (doc) => doc['version_id'] = 'someone-else');
      expect((await verifier().verify(b)).problem, DesignProblem.versionMismatch);
    });

    test('3. a target without this platform or app version: wrong target', () async {
      final ios = await signer.publish(tealDesignJson(), platforms: ['ios']);
      expect((await verifier().verify(ios)).problem, DesignProblem.wrongTarget);
      final newer = await signer.publish(tealDesignJson(), minAppVersion: '1.0.7');
      expect((await verifier().verify(newer)).problem, DesignProblem.wrongTarget);
      final older = await signer.publish(tealDesignJson(), maxAppVersion: '1.0.5');
      expect((await verifier().verify(older)).problem, DesignProblem.wrongTarget);
      expect((await verifier(appVersion: '').verify(newer)).problem, DesignProblem.wrongTarget, reason: 'an unknown app version is outside every range');
      final both = await signer.publish(tealDesignJson(), platforms: ['android', 'ios'], minAppVersion: '1.0.6', maxAppVersion: '1.0.6');
      expect((await verifier(appVersion: '1.0.6+7').verify(both)).ok, isTrue, reason: 'the build number is ignored');
      expect((await verifier(platform: 'ios').verify(both)).ok, isTrue);
      final noTarget = await signer.publish(tealDesignJson(), doc: (doc) => doc.remove('target'));
      expect((await verifier().verify(noTarget)).problem, DesignProblem.wrongTarget);
    });

    test('4. a value missing, malformed or out of range: the whole file is discarded', () async {
      final cases = <String, Map<String, Object?>>{
        'radius above its range': withValue(tealDesignJson(), 'radii.card', 33),
        'gutter below its range': withValue(tealDesignJson(), 'spacing.gutter', 7),
        'a half step where only whole dp': withValue(tealDesignJson(), 'radii.control', 10.5),
        'a focus ring off its 0.5 step': withValue(tealDesignJson(), 'components.input.focus_ring_width', 1.25),
        'a number as a string': withValue(tealDesignJson(), 'radii.tile', '12'),
        'a colour that isn\'t #RRGGBB': withValue(tealDesignJson(), 'colors.light.accent', '#12345'),
        'a named colour': withValue(tealDesignJson(), 'colors.dark.text', 'white'),
        'a translucent colour where only opaque': withValue(tealDesignJson(), 'colors.light.canvas', '#F1F6F580'),
        'a translucent service colour': withValue(tealDesignJson(), 'service_colors.light.documents.bg', '#E6EEFF80'),
        'a missing palette colour': withValue(tealDesignJson(), 'colors.dark.link', null, remove: true),
        'a missing group': withValue(tealDesignJson(), 'spacing', null, remove: true),
        'a missing section flag': withValue(tealDesignJson(), 'sections.shop.offers', null, remove: true),
        'a section flag that isn\'t a boolean': withValue(tealDesignJson(), 'sections.review.pickup', 'no'),
        'a font weight the app doesn\'t bundle': withValue(tealDesignJson(), 'typography.scale.body.weight', 450),
        'a button label weight of 400': withValue(tealDesignJson(), 'components.button.label_weight', 400),
        'a type size out of its range': withValue(tealDesignJson(), 'typography.scale.body.size', 30),
        'a line height above twice the size': withValue(tealDesignJson(), 'typography.scale.caption.line_height', 30),
        'a line height below the size': withValue(tealDesignJson(), 'typography.scale.title1.line_height', 20),
        'letter spacing off its 0.1 step': withValue(tealDesignJson(), 'typography.scale.body.letter_spacing', 0.05),
        'a font the app doesn\'t bundle': withValue(tealDesignJson(), 'typography.font_family', 'Roboto'),
        'an unknown choice': withValue(tealDesignJson(), 'components.card.style', 'shadowed'),
        'default buttons taller than large ones': withValue(withValue(tealDesignJson(), 'components.button.height_md', 52), 'components.button.height_lg', 50),
        'rows with a tile shorter than other rows': withValue(withValue(tealDesignJson(), 'components.list_row.min_height', 60), 'components.list_row.leading_min_height', 56),
        'a chip shorter than its range': withValue(tealDesignJson(), 'components.chip.min_height', 36),
        'a chip under the 48 dp touch target': withValue(tealDesignJson(), 'components.chip.min_height', 44),
        'a field under the 48 dp touch target': withValue(tealDesignJson(), 'components.input.min_height', 44),
        'a row under the 48 dp touch target': withValue(tealDesignJson(), 'components.list_row.min_height', 44),
      };
      for (final entry in cases.entries) {
        final file = await signer.publish(entry.value);
        final check = await verifier().verify(file);
        expect(check.problem, DesignProblem.badValues, reason: '${entry.key}: $check');
      }
      // Equal heights are fine (small buttons as tall as default ones, rows as tall with or without a tile).
      final equal = await signer.publish(withValue(withValue(tealDesignJson(), 'components.button.height_sm', 40), 'components.button.height_md', 40));
      expect((await verifier().verify(equal)).ok, isTrue);
    });

    test('translucent colours where the server allows them', () async {
      final file = await signer.publish(withValue(withValue(tealDesignJson(), 'colors.light.overlay', '#00000080'), 'colors.dark.brandOverlay', '#ffffff33'));
      final check = await verifier().verify(file);
      expect(check.ok, isTrue, reason: '$check');
      expect(check.design!.light.overlay, const Color(0x80000000));
      expect(check.design!.dark.brandOverlay, const Color(0x33FFFFFF));
    });
  });

  group('the runtime', () {
    late TestClock clock;
    late FakeDesignSource source;

    setUp(() {
      clock = TestClock();
      source = FakeDesignSource();
      SharedPreferences.setMockInitialValues({});
    });

    Future<DesignRuntime> start({String appVersion = '1.0.6'}) async {
      final prefs = await SharedPreferences.getInstance();
      final runtime = await DesignRuntime.start(preferences: prefs, source: source, trustedKeys: signer.trusted, appVersion: appVersion, platform: 'android', clock: clock.call);
      addTearDown(runtime.dispose);
      return runtime;
    }

    Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

    test('first start: the built-in design and a random install id kept for the next starts', () async {
      final runtime = await start();
      expect(runtime.active.isBuiltIn, isTrue);
      expect(runtime.installId, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect((await prefs()).getString('pb_install_id'), runtime.installId);
      final again = await start();
      expect(again.installId, runtime.installId);
    });

    test("asks after the first frame: platform, version, install, schema, and no account; a new file waits for a safe moment", () async {
      final runtime = await start();
      var notified = 0;
      runtime.addListener(() => notified++);
      final file = await signer.publish(tealDesignJson(), version: 3);
      source.reply(ok(file));
      runtime.firstFrameShown();
      await pumpEventQueue();
      expect(source.requests.single.platform, 'android');
      expect(source.requests.single.appVersion, '1.0.6');
      expect(source.requests.single.installId, runtime.installId);
      expect(source.requests.single.schema, 1);
      expect(source.requests.single.etag, isNull);
      // Kept, verified, waiting: the screen in use keeps the design it was drawn with.
      expect(runtime.active.isBuiltIn, isTrue);
      expect(runtime.pending!.version, 3);
      expect(DesignEnvelope.tryParse(jsonDecode((await prefs()).getString(DesignPrefs.file)!))!.versionId, file.versionId);

      // Back from the background before 30 s: still the same design.
      runtime.lifecycleChanged(AppLifecycleState.inactive);
      runtime.lifecycleChanged(AppLifecycleState.hidden);
      runtime.lifecycleChanged(AppLifecycleState.paused);
      clock.advance(const Duration(seconds: 29));
      runtime.lifecycleChanged(AppLifecycleState.resumed);
      expect(runtime.active.isBuiltIn, isTrue);
      final before = notified;
      // A resume after 30 s in the background: applied whole, and the app is told.
      runtime.lifecycleChanged(AppLifecycleState.paused);
      clock.advance(const Duration(seconds: 30));
      runtime.lifecycleChanged(AppLifecycleState.resumed);
      expect(runtime.active.version, 3);
      expect(runtime.pending, isNull);
      expect(notified, before + 1);
      expect(runtime.tryingVersionId, file.versionId, reason: 'on trial until it has run 10 s');
      expect(source.requests, hasLength(1), reason: 'asked 1 minute ago: not again on resume');
    });

    test('a cold start applies the kept file before the first frame, without the network', () async {
      final file = await signer.publish(tealDesignJson(), version: 4);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(file.toJson()));
      final runtime = await start();
      expect(runtime.active.version, 4);
      expect(runtime.active.radii.card, 28);
      expect(source.requests, isEmpty);
      expect(runtime.tryingVersionId, file.versionId, reason: 'a version this install has not run yet');
    });

    test('a kept file that no longer verifies is deleted: the built-in design', () async {
      final file = await signer.publish(tealDesignJson(), version: 4);
      final text = utf8.decode(base64.decode(file.payload)).replaceFirst('"gutter":24', '"gutter":8');
      final tampered = DesignEnvelope(version: 4, versionId: file.versionId, schemaVersion: 1, keyId: file.keyId, payload: base64.encode(utf8.encode(text)), signature: file.signature);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(tampered.toJson()));
      final runtime = await start();
      expect(runtime.active.isBuiltIn, isTrue);
      expect(runtime.startNote, contains('badSignature'));
      expect((await prefs()).getString(DesignPrefs.file), isNull);

      // Signed with a key a later build no longer trusts, or for app versions this build isn't: the same.
      final foreign = await stranger.publish(tealDesignJson(), version: 5);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(foreign.toJson()));
      expect((await start()).active.isBuiltIn, isTrue);
      final old = await signer.publish(tealDesignJson(), version: 6, maxAppVersion: '1.0.5');
      (await prefs()).setString(DesignPrefs.file, jsonEncode(old.toJson()));
      expect((await start()).active.isBuiltIn, isTrue);
      (await prefs()).setString(DesignPrefs.file, '{"not": "a file"}');
      expect((await start()).active.isBuiltIn, isTrue);
    });

    test('304 keeps the kept file (asked with its ETag); errors and timeouts keep what there is', () async {
      final file = await signer.publish(tealDesignJson(), version: 4, etag: '"pbd-4-abc-def"');
      (await prefs()).setString(DesignPrefs.file, jsonEncode(file.toJson()));
      final runtime = await start();
      source.reply(notModified);
      await runtime.fetch();
      expect(source.requests.last.etag, '"pbd-4-abc-def"');
      expect(runtime.active.version, 4);
      expect(runtime.pending, isNull);
      for (final reason in ['HTTP 404', 'HTTP 429', 'HTTP 500', 'no answer (DioException)', 'malformed JSON']) {
        source.reply(DesignAnswer.failed(reason));
        await runtime.fetch(force: true);
        expect(runtime.active.version, 4, reason: reason);
        expect(runtime.pending, isNull, reason: reason);
        expect((await prefs()).getString(DesignPrefs.file), isNotNull, reason: reason);
      }
    });

    test('204: the kept file is deleted and the built-in design comes back at the next safe moment (a rollback)', () async {
      final file = await signer.publish(tealDesignJson(), version: 4);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(file.toJson()));
      final runtime = await start();
      source.reply(noContent);
      await runtime.fetch();
      expect((await prefs()).getString(DesignPrefs.file), isNull);
      expect(runtime.active.version, 4, reason: 'not mid-screen');
      expect(runtime.pending!.isBuiltIn, isTrue);
      runtime.lifecycleChanged(AppLifecycleState.paused);
      clock.advance(const Duration(minutes: 1));
      runtime.lifecycleChanged(AppLifecycleState.resumed);
      expect(runtime.active.isBuiltIn, isTrue);
      expect((await start()).active.isBuiltIn, isTrue, reason: 'and at the next cold start');

      // Nothing applied and nothing published: nothing waits either.
      SharedPreferences.setMockInitialValues({});
      final fresh = await start();
      source.reply(noContent);
      await fresh.fetch();
      expect(fresh.pending, isNull);
    });

    test('a rollback to an older version: the older file is kept and applied at the next cold start', () async {
      final v5 = await signer.publish(tealDesignJson(), version: 5);
      final v4 = await signer.publish(withValue(tealDesignJson(), 'radii.card', 8), version: 4);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(v5.toJson()));
      final runtime = await start();
      expect(runtime.active.version, 5);
      source.reply(ok(v4));
      await runtime.fetch();
      expect(runtime.pending!.version, 4);
      final next = await start();
      expect(next.active.version, 4);
      expect(next.active.radii.card, 8);
    });

    test('the same version again (re-signed after a key change): kept, nothing to apply', () async {
      final file = await signer.publish(tealDesignJson(), version: 4, etag: '"a"');
      (await prefs()).setString(DesignPrefs.file, jsonEncode(file.toJson()));
      final runtime = await start();
      source.reply(ok(file.withEtag('"b"')));
      await runtime.fetch();
      expect(runtime.pending, isNull);
      expect(DesignEnvelope.tryParse(jsonDecode((await prefs()).getString(DesignPrefs.file)!))!.etag, '"b"');
    });

    test("a 200 that doesn't verify is ignored: the kept file stays", () async {
      final kept = await signer.publish(tealDesignJson(), version: 4);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(kept.toJson()));
      final runtime = await start();
      for (final bad in [
        await stranger.publish(tealDesignJson(), version: 5),
        await signer.publish(withValue(tealDesignJson(), 'radii.hero', 41), version: 5),
        await signer.publish(tealDesignJson(), version: 5, platforms: ['ios']),
      ]) {
        source.reply(ok(bad));
        await runtime.fetch(force: true);
        expect(runtime.pending, isNull);
        expect(DesignEnvelope.tryParse(jsonDecode((await prefs()).getString(DesignPrefs.file)!))!.version, 4);
      }
    });

    test('asks at most every max-age (300 s), on resume only after 15 minutes, one request at a time', () async {
      final runtime = await start();
      source.fallback = notModified;
      runtime.firstFrameShown();
      await pumpEventQueue();
      expect(source.requests, hasLength(1));
      // A second cold start within 300 s: no request.
      final second = await start();
      second.firstFrameShown();
      await pumpEventQueue();
      expect(source.requests, hasLength(1));
      // Resumes: not before 15 minutes.
      clock.advance(const Duration(minutes: 10));
      runtime.lifecycleChanged(AppLifecycleState.paused);
      runtime.lifecycleChanged(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(source.requests, hasLength(1));
      clock.advance(const Duration(minutes: 6));
      runtime.lifecycleChanged(AppLifecycleState.paused);
      runtime.lifecycleChanged(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(source.requests, hasLength(2));
      // Two triggers at once share one request.
      clock.advance(const Duration(minutes: 20));
      final a = runtime.fetch(), b = runtime.fetch();
      await Future.wait([a, b]);
      expect(source.requests, hasLength(3));
      // A cold start 300 s after the last request asks again.
      clock.advance(const Duration(seconds: 300));
      final third = await start();
      third.firstFrameShown();
      await pumpEventQueue();
      expect(source.requests, hasLength(4));
    });

    test("an app that doesn't know its version doesn't ask", () async {
      final runtime = await start(appVersion: '');
      runtime.firstFrameShown();
      await pumpEventQueue();
      expect(source.requests, isEmpty);
    });

    test('crash guard: two starts in a row with a new version still on trial drop it and refuse it until another comes', () async {
      final good = await signer.publish(withValue(tealDesignJson(), 'radii.card', 8), version: 4);
      final bad = await signer.publish(tealDesignJson(), version: 5);
      final p = await prefs();
      p.setString(DesignPrefs.good, jsonEncode(good.toJson()));
      p.setString(DesignPrefs.file, jsonEncode(bad.toJson()));

      // Start 1 applies v5 on trial; the app dies before 10 s (no trial end).
      final first = await start();
      expect(first.active.version, 5);
      expect(jsonDecode(p.getString(DesignPrefs.trying)!), {'version_id': bad.versionId, 'starts': 0});
      // Start 2 finds the mark: one strike, still v5.
      final second = await start();
      expect(second.active.version, 5);
      expect(jsonDecode(p.getString(DesignPrefs.trying)!), {'version_id': bad.versionId, 'starts': 1});
      // Start 3 finds it again: v5 is dropped; the previous good file is used.
      final third = await start();
      expect(third.active.version, 4);
      expect(third.active.radii.card, 8);
      expect(third.startNote, contains('dropped v5'));
      expect(p.getString(DesignPrefs.refused), bad.versionId);
      expect(p.getString(DesignPrefs.trying), isNull);
      expect(DesignEnvelope.tryParse(jsonDecode(p.getString(DesignPrefs.file)!))!.version, 4);

      // The server still sends v5: refused.
      source.reply(ok(bad));
      await third.fetch();
      expect(third.pending, isNull);
      expect(DesignEnvelope.tryParse(jsonDecode(p.getString(DesignPrefs.file)!))!.version, 4);
      // Another version: accepted, and v5 is no longer remembered.
      final v6 = await signer.publish(withValue(tealDesignJson(), 'radii.card', 20), version: 6);
      source.reply(ok(v6));
      await third.fetch(force: true);
      expect(third.pending!.version, 6);
      expect(p.getString(DesignPrefs.refused), isNull);
    });

    test('crash guard without a previous good file: the built-in design', () async {
      final bad = await signer.publish(tealDesignJson(), version: 5);
      (await prefs()).setString(DesignPrefs.file, jsonEncode(bad.toJson()));
      expect((await start()).active.version, 5);
      expect((await start()).active.version, 5);
      final third = await start();
      expect(third.active.isBuiltIn, isTrue);
      expect((await prefs()).getString(DesignPrefs.file), isNull);
    });

    testWidgets('crash guard: a version that runs 10 s after its first frame becomes the last good file', (tester) async {
      late DesignRuntime runtime;
      final file = await tester.runAsync(() => signer.publish(tealDesignJson(), version: 5));
      final p = await prefs();
      p.setString(DesignPrefs.file, jsonEncode(file!.toJson()));
      await tester.runAsync(() async => runtime = await DesignRuntime.start(preferences: p, source: source, trustedKeys: signer.trusted, appVersion: '1.0.6', platform: 'android', clock: clock.call));
      await tester.pumpWidget(DesignUpdates(runtime: runtime, child: const SizedBox()));
      expect(runtime.tryingVersionId, file.versionId);
      await tester.pump(const Duration(seconds: 9));
      expect(p.getString(DesignPrefs.trying), isNotNull);
      await tester.pump(const Duration(seconds: 2));
      expect(runtime.tryingVersionId, isNull);
      expect(p.getString(DesignPrefs.trying), isNull);
      expect(DesignEnvelope.tryParse(jsonDecode(p.getString(DesignPrefs.good)!))!.versionId, file.versionId);
      // The next start: no trial, no strikes.
      late DesignRuntime next;
      await tester.runAsync(() async => next = await DesignRuntime.start(preferences: p, source: source, trustedKeys: signer.trusted, appVersion: '1.0.6', platform: 'android', clock: clock.call));
      expect(next.active.version, 5);
      expect(next.tryingVersionId, isNull);
      await tester.pumpWidget(const SizedBox());
      runtime.dispose();
      next.dispose();
    });
  });

  group('the endpoint client', () {
    Future<(DesignAnswer, RequestOptions)> answer(int status, {String? body, Map<String, List<String>> headers = const {}, Object? error, String? etag}) async {
      final adapter = _Adapter(status, body: body, headers: headers, error: error);
      final source = HttpDesignSource(dio: Dio(BaseOptions(baseUrl: 'http://api.test/v1/api', validateStatus: (_) => true, responseType: ResponseType.plain)), adapter: adapter);
      final result = await source.fetch(platform: 'android', appVersion: '1.0.6', installId: 'abcdefabcdefabcdef', schema: 1, etag: etag);
      return (result, adapter.seen!);
    }

    test("asks GET /app/design with the contract's parameters, the ETag, and no account", () async {
      final file = await signer.publish(tealDesignJson(), version: 7);
      final (result, request) = await answer(
        200,
        body: jsonEncode({'success': true, 'data': file.toJson()..remove('etag')}),
        headers: {'etag': ['"pbd-7-x-y"'], 'cache-control': ['private, max-age=300']},
        etag: '"pbd-6-x-y"',
      );
      expect(request.method, 'GET');
      expect(request.uri.path, '/v1/api/app/design');
      expect(request.uri.queryParameters, {'platform': 'android', 'app_version': '1.0.6', 'install': 'abcdefabcdefabcdef', 'schema': '1'});
      expect(request.headers['If-None-Match'], '"pbd-6-x-y"');
      expect(request.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(request.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
      expect(result.kind, DesignAnswerKind.file);
      expect(result.file!.version, 7);
      expect(result.file!.etag, '"pbd-7-x-y"');
      expect(result.file!.payload, file.payload);
      expect(result.maxAge, const Duration(seconds: 300));
    });

    test('304, 204, 400, 404, 429, 500, malformed JSON, a malformed file, no network', () async {
      expect((await answer(304)).$1.kind, DesignAnswerKind.notModified);
      expect((await answer(204, headers: {'cache-control': ['private, max-age=120']})).$1.maxAge, const Duration(seconds: 120));
      expect((await answer(204)).$1.kind, DesignAnswerKind.noContent);
      for (final status in [400, 404, 429, 500, 503]) {
        expect((await answer(status, body: '{"success":false}')).$1.reason, 'HTTP $status');
      }
      expect((await answer(200, body: 'not json')).$1.reason, 'malformed JSON');
      expect((await answer(200, body: '{"success":true,"data":{"version":"7"}}')).$1.reason, 'malformed answer');
      expect((await answer(200, body: '{"success":false}')).$1.kind, DesignAnswerKind.failed);
      expect((await answer(0, error: const SocketException('offline'))).$1.kind, DesignAnswerKind.failed);
    });
  });

  group('drawing', () {
    final teal = tealDesign();

    Future<void> pumpKit(WidgetTester tester, {PbDesign? design, Brightness brightness = Brightness.light, double textScale = 1}) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.binding.setSurfaceSize(const Size(412, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        // No theme animation: each pump draws the given design at once.
        themeAnimationDuration: Duration.zero,
        theme: buildTheme(brightness, design),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SizedBox(height: 8),
              PbButton(key: const ValueKey('primary'), label: 'Pay', onPressed: () {}),
              PbButton(key: const ValueKey('small'), label: 'Edit', size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: () {}),
              const SizedBox(height: 8),
              PbCard(key: const ValueKey('card'), child: const PbText('A card')),
              const SizedBox(height: 8),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: PbTextField(key: const ValueKey('field'), label: 'Email', controller: controller)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: PbTextField(key: const ValueKey('password'), label: 'Password', controller: controller, password: true)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ChipGroup(children: [
                  PbChip(key: const ValueKey('chip'), label: 'A4', selected: true, onPressed: () {}),
                  PbChip(key: const ValueKey('chip2'), label: 'Letter', onPressed: () {}),
                ]),
              ),
              ListSection(children: [ListRow(key: const ValueKey('row'), title: 'Profile', onPressed: () {})]),
              PbTabBar(tabs: const [TabSpec('Home', Icons.home), TabSpec('Orders', Icons.list)], index: 0, onSelect: (_) {}),
            ]),
          ),
        ),
      ));
      // Let the kit's 100–150 ms transitions (colours, sizes) finish.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    BoxDecoration buttonBox(WidgetTester tester, String key) =>
        tester.widget<AnimatedContainer>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(AnimatedContainer)).first).decoration! as BoxDecoration;

    testWidgets('a published palette, radius, spacing and component styles change what is drawn', (tester) async {
      await pumpKit(tester);
      final builtInButton = buttonBox(tester, 'primary');
      expect(builtInButton.color, Palette.light.accent);
      expect(builtInButton.borderRadius, BorderRadius.circular(8));
      expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, isNull, reason: 'the theme draws the canvas');
      expect(Theme.of(tester.element(find.byType(Scaffold))).scaffoldBackgroundColor, Palette.light.canvas);
      final builtInCardPadding = tester.getTopLeft(find.text('A card')).dx - tester.getTopLeft(find.byKey(const ValueKey('card'))).dx;
      expect(builtInCardPadding, 12 + 16, reason: 'gutter + card padding');
      expect(tester.getSize(find.byKey(const ValueKey('primary'))).height, 48, reason: '44 dp drawn in a 48 dp tap area');

      await pumpKit(tester, design: teal);
      final button = buttonBox(tester, 'primary');
      expect(button.color, const Color(0xFF0B6E66), reason: 'the file’s accent');
      expect(button.borderRadius, BorderRadius.circular(PbRadii.pill), reason: 'pill buttons');
      expect(Theme.of(tester.element(find.byType(Scaffold))).scaffoldBackgroundColor, const Color(0xFFF1F6F5));
      expect(tester.getSize(find.descendant(of: find.byKey(const ValueKey('primary')), matching: find.byType(AnimatedContainer)).first).height, 48, reason: 'height_md 48');
      expect(tester.getTopLeft(find.text('A card')).dx - tester.getTopLeft(find.byKey(const ValueKey('card'))).dx, 24 + 20, reason: 'gutter 24 + card padding 20');
      final cardBox = tester.widget<Container>(find.descendant(of: find.byKey(const ValueKey('card')), matching: find.byType(Container)).first);
      expect((cardBox.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(28));
      expect((cardBox.decoration! as BoxDecoration).boxShadow, isEmpty, reason: 'outlined cards have no shadow');
      expect((cardBox.foregroundDecoration! as BoxDecoration).border, isNotNull, reason: 'outlined in light too');
      final chip = tester.widget<AnimatedContainer>(find.descendant(of: find.byKey(const ValueKey('chip')), matching: find.byType(AnimatedContainer)));
      final chipBox = chip.decoration! as BoxDecoration;
      expect(chipBox.color, const Color(0xFF0B6E66), reason: 'filled selected chips');
      expect(chipBox.borderRadius, BorderRadius.circular(18), reason: 'rounded = the control radius');
      expect((chipBox.border! as Border).top.width, 2);
      final chipText = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('chip')), matching: find.byType(Text)));
      expect(chipText.style!.color, Colors.white, reason: 'text on accent');
      expect(tester.widget<Text>(find.text('Profile')).style!.fontSize, 17, reason: 'body 17');
      expect(tester.getSize(find.descendant(of: find.byType(PbTabBar), matching: find.byType(SizedBox)).first).height, 72);
      final selectedTab = tester.widget<Text>(find.text('Home'));
      expect(selectedTab.style!.color, const Color(0xFF08524C), reason: 'selected tab in accentText');
      expect(selectedTab.style!.fontSize, 13);
      final field = tester.widget<AnimatedContainer>(find.descendant(of: find.byKey(const ValueKey('field')), matching: find.byType(AnimatedContainer)));
      expect(field.constraints!.minHeight, 52);
      expect((field.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(18));

      await pumpKit(tester, design: teal, brightness: Brightness.dark);
      expect(buttonBox(tester, 'primary').color, const Color(0xFF0E7F75), reason: 'the dark palette');
      expect(Theme.of(tester.element(find.byType(Scaffold))).scaffoldBackgroundColor, const Color(0xFF0E1817));
    });

    testWidgets("the Google button follows the large buttons' height and shape; alert buttons are 48 dp", (tester) async {
      for (final (design, height, radius) in [(null, 48.0, 8.0), (teal, 56.0, PbRadii.pill)]) {
        await tester.pumpWidget(MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: buildTheme(Brightness.light, design),
          home: Scaffold(body: Center(child: GoogleButton(label: 'Continue with Google', onPressed: () {}))),
        ));
        await tester.pump(const Duration(milliseconds: 200));
        final box = tester.widget<AnimatedContainer>(find.descendant(of: find.byType(GoogleButton), matching: find.byType(AnimatedContainer)));
        expect(box.constraints!.minHeight, height);
        expect((box.decoration! as BoxDecoration).borderRadius, BorderRadius.circular(radius));
      }
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light, teal),
        home: Builder(builder: (context) => Center(child: TextButton(onPressed: () => confirmAction(context, title: 'Sign out?', confirmLabel: 'Sign out', destructive: true), child: const Text('open')))),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.bySemanticsLabel('Sign out')).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.bySemanticsLabel('Cancel')).height, greaterThanOrEqualTo(48));
    });

    for (final (name, design) in [('built-in design', null), ('published design', teal)]) {
      for (final textScale in [1.0, 2.0]) {
        testWidgets('touch targets stay 48 dp with the $name at ${textScale}x text: fields, eye, chips, small buttons, rows', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpKit(tester, design: design, textScale: textScale);
          final field = find.descendant(of: find.byKey(const ValueKey('field')), matching: find.byType(TextField));
          expect(tester.getSize(field).height, greaterThanOrEqualTo(48));
          expect(tester.getSize(find.bySemanticsLabel('Show password')), const Size(48, 48));
          expect(tester.getSize(find.byKey(const ValueKey('chip'))).height, greaterThanOrEqualTo(48));
          expect(tester.getSize(find.byKey(const ValueKey('small'))).height, greaterThanOrEqualTo(48));
          expect(tester.getSize(find.byKey(const ValueKey('row'))).height, greaterThanOrEqualTo(48));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          expect(tester.takeException(), isNull);
          semantics.dispose();
        });
      }
    }

    testWidgets('the running app redraws with a new design at a safe moment, not before', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final clock = TestClock();
      final source = FakeDesignSource();
      final file = await tester.runAsync(() => signer.publish(tealDesignJson(), version: 9));
      source.reply(ok(file!));
      late DesignRuntime runtime;
      await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        runtime = await DesignRuntime.start(preferences: prefs, source: source, trustedKeys: signer.trusted, appVersion: '1.0.6', platform: 'android', clock: clock.call);
      });
      await tester.pumpWidget(DesignUpdates(
        runtime: runtime,
        child: ListenableBuilder(
          listenable: runtime,
          builder: (context, _) => MaterialApp(
            theme: buildTheme(Brightness.light, runtime.active),
            home: Scaffold(body: Center(child: PbButton(key: const ValueKey('primary'), label: 'Pay', onPressed: () {}))),
          ),
        ),
      ));
      // The first frame asked the API; the answer is kept but the screen keeps its design.
      for (var i = 0; i < 20 && runtime.pending == null; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
      expect(source.requests, hasLength(1));
      expect(runtime.pending!.version, 9);
      expect(buttonBox(tester, 'primary').color, Palette.light.accent);
      // 30 s in the background, then back: the whole design changes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.advance(const Duration(seconds: 31));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(runtime.active.version, 9);
      expect(buttonBox(tester, 'primary').color, const Color(0xFF0B6E66));
      expect(buttonBox(tester, 'primary').borderRadius, BorderRadius.circular(PbRadii.pill));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpWidget(const SizedBox());
      runtime.dispose();
    });

    testWidgets('section flags: each hides its own section; a design without a theme is the built-in one', (tester) async {
      final hidden = <DesignSection, bool>{};
      for (final section in DesignSection.values) {
        final design = PbDesign.fromJson(withValue(builtInDesignJson(), 'sections.${section.key}', false), version: 2, versionId: 'v2');
        await tester.pumpWidget(MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: buildTheme(Brightness.light, design),
          home: Builder(builder: (context) {
            for (final s in DesignSection.values) {
              hidden[s] = !context.shows(s);
            }
            return const SizedBox();
          }),
        ));
        expect([for (final s in DesignSection.values) if (hidden[s]!) s], [section]);
      }
      await tester.pumpWidget(Builder(builder: (context) {
        expect(identical(context.design, PbDesign.builtIn), isTrue);
        return const SizedBox();
      }));
    });
  });
}

/// One canned HTTP answer; remembers the request.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.status, {this.body, this.headers = const {}, this.error});
  final int status;
  final String? body;
  final Map<String, List<String>> headers;
  final Object? error;
  RequestOptions? seen;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen = options;
    if (error != null) throw DioException.connectionError(requestOptions: options, reason: 'offline', error: error);
    return ResponseBody.fromString(body ?? '', status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}
