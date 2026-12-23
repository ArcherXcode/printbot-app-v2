import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../format.dart' as format show appVersion;
import '../theme/design.dart';
import 'design_file.dart';
import 'trusted_keys.dart';

/// Over-the-air appearance: design files served by our own API (backend docs/design-files.md, "The contract for the
/// Flutter app"; this app's side is docs/design-files.md). Data only, never code: colours, sizes, type, component
/// styles and which optional sections show.
///
///  * Start ([DesignRuntime.start], before `runApp`): the last good file is read and verified again (key, signature,
///    values) and applied before the first frame; nothing waits for the network. A file that no longer verifies is
///    deleted and the built-in design is used.
///  * Asking ([fetch]): once after the first frame of a cold start and on resume when the last request was more than
///    15 minutes ago, never more often than the answer's `max-age` (300 s); one request at a time, 10 s timeout, no
///    retries. 200 → verified and kept; 304 → keep; 204 → back to the built-in design; anything else → keep.
///  * Applying: a new file (or a 204's "back to built-in") waits for a safe moment, the next cold start or a resume after
///    at least 30 s in the background, never while a screen is in use; it is applied whole or not at all.
///  * Crash guard: a newly applied version is marked "trying" until 10 s after it is drawn. Two starts in a row that find
///    the mark still set drop it (the previous good file or the built-in design is used) and refuse its id until the
///    server sends another version.

/// SharedPreferences keys (the install id's name is part of the contract).
abstract final class DesignPrefs {
  /// A random UUID v4 made on first launch; never tied to the account. It only picks the install's rollout bucket.
  static const installId = 'pb_install_id';

  /// The newest verified file: `{version, version_id, schema_version, key_id, payload, signature, etag}`.
  static const file = 'pb_design.file';

  /// The last file that ran 10 s after being drawn (the crash guard's fallback).
  static const good = 'pb_design.good';

  /// `{version_id, starts}` while a newly applied version hasn't yet run 10 s.
  static const trying = 'pb_design.trying';

  /// A version id dropped by the crash guard, refused until the server sends another version.
  static const refused = 'pb_design.refused';

  /// When the API was last asked (ms since the epoch), and the `max-age` it answered with (seconds).
  static const lastRequest = 'pb_design.last_request';
  static const maxAge = 'pb_design.max_age';
}

/// What the endpoint answered.
enum DesignAnswerKind { file, notModified, noContent, failed }

class DesignAnswer {
  const DesignAnswer(this.kind, {this.file, this.maxAge, this.reason});
  const DesignAnswer.failed(String this.reason)
      : kind = DesignAnswerKind.failed,
        file = null,
        maxAge = null;
  final DesignAnswerKind kind;

  /// The 200's file, with its ETag.
  final DesignEnvelope? file;

  /// `Cache-Control: max-age`, when the server sent one.
  final Duration? maxAge;
  final String? reason;
}

/// Where design files come from: the API, or a fake in tests.
abstract interface class DesignSource {
  Future<DesignAnswer> fetch({required String platform, required String appVersion, required String installId, required int schema, String? etag});
}

/// `GET {API}/v1/api/app/design?platform=&app_version=&install=&schema=` with its own Dio: no `Authorization` header and
/// no cookies (the endpoint is public; the account is never sent), 10 s timeouts.
class HttpDesignSource implements DesignSource {
  HttpDesignSource({Dio? dio, HttpClientAdapter? adapter})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: AppConfig.apiBaseUrl,
              connectTimeout: timeout,
              receiveTimeout: timeout,
              sendTimeout: timeout,
              validateStatus: (_) => true,
              responseType: ResponseType.plain,
            )) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  static const timeout = Duration(seconds: 10);
  final Dio _dio;

  @override
  Future<DesignAnswer> fetch({required String platform, required String appVersion, required String installId, required int schema, String? etag}) async {
    final Response<String> response;
    try {
      response = await _dio
          .get<String>(
            '/app/design',
            queryParameters: {'platform': platform, 'app_version': appVersion, 'install': installId, 'schema': '$schema'},
            options: Options(headers: {'If-None-Match': ?etag}),
          )
          .timeout(timeout + const Duration(seconds: 1));
    } catch (error) {
      return DesignAnswer.failed('no answer (${error.runtimeType})');
    }
    final maxAge = _maxAge(response.headers.value('cache-control'));
    switch (response.statusCode) {
      case 304:
        return DesignAnswer(DesignAnswerKind.notModified, maxAge: maxAge);
      case 204:
        return DesignAnswer(DesignAnswerKind.noContent, maxAge: maxAge);
      case 200:
        Object? body;
        try {
          body = jsonDecode(response.data ?? '');
        } on FormatException {
          return const DesignAnswer.failed('malformed JSON');
        }
        final data = body is Map && body['success'] == true ? body['data'] : null;
        final file = DesignEnvelope.tryParse(data, etag: response.headers.value('etag'));
        if (file == null) return const DesignAnswer.failed('malformed answer');
        return DesignAnswer(DesignAnswerKind.file, file: file, maxAge: maxAge);
      default:
        return DesignAnswer.failed('HTTP ${response.statusCode}');
    }
  }

  static Duration? _maxAge(String? cacheControl) {
    final match = RegExp(r'max-age=(\d+)').firstMatch(cacheControl ?? '');
    return match == null ? null : Duration(seconds: int.parse(match[1]!));
  }
}

/// `android` or `ios`, as the endpoint names them.
String get designPlatform => defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

/// The running app's design and its updates. Listen to it (it notifies when a new design is applied).
class DesignRuntime extends ChangeNotifier {
  DesignRuntime._(
    this._prefs,
    this._clock,
    this._active, {
    required this.source,
    required this.verifier,
    required this.installId,
    required this.appVersion,
    required this.platform,
    required this.startNote,
  });

  /// How long the app must have been in the background before a waiting design is applied on resume.
  static const backgroundMinimum = Duration(seconds: 30);

  /// On resume, ask again only when the last request is older than this.
  static const resumeInterval = Duration(minutes: 15);

  /// The least time between requests until the server says otherwise (`Cache-Control: max-age`).
  static const defaultMaxAge = Duration(seconds: 300);

  /// How long a newly applied version must run after it is drawn to count as good (crash guard).
  static const trialPeriod = Duration(seconds: 10);

  /// Starts with the last good file (verified again) or the built-in design. Reads storage and checks the signature
  /// (no network), so `main()` awaits it before `runApp`.
  static Future<DesignRuntime> start({
    required SharedPreferences preferences,
    DesignSource? source,
    Map<String, String>? trustedKeys,
    String? appVersion,
    String? platform,
    DateTime Function()? clock,
  }) async {
    final version = appVersion ?? _appVersion;
    final os = platform ?? designPlatform;
    final verifier = DesignVerifier(trustedKeys: trustedKeys ?? trustedDesignKeys, platform: os, appVersion: version);
    var installId = preferences.getString(DesignPrefs.installId);
    if (installId == null || !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(installId)) {
      installId = const Uuid().v4();
      await preferences.setString(DesignPrefs.installId, installId);
    }

    final file = _read(preferences, DesignPrefs.file);
    final good = _read(preferences, DesignPrefs.good);
    var trying = _readJson(preferences, DesignPrefs.trying);
    var note = 'nothing kept';

    // Crash guard: a version still on trial from the last start didn't run 10 s after being drawn.
    var candidate = file;
    if (candidate != null && trying != null && trying['version_id'] == candidate.versionId) {
      final starts = ((trying['starts'] as num?)?.toInt() ?? 0) + 1;
      if (starts >= 2) {
        await preferences.remove(DesignPrefs.file);
        await preferences.remove(DesignPrefs.trying);
        await preferences.setString(DesignPrefs.refused, candidate.versionId);
        note = 'dropped v${candidate.version} (${candidate.versionId}): two starts in a row found it still on trial';
        trying = null;
        candidate = good != null && good.versionId != candidate.versionId ? good : null;
      } else {
        trying = {'version_id': candidate.versionId, 'starts': starts};
        await preferences.setString(DesignPrefs.trying, jsonEncode(trying));
      }
    } else if (trying != null) {
      await preferences.remove(DesignPrefs.trying);
      trying = null;
    }

    // The kept file is verified again (key, signature, target, values); anything wrong means the built-in design.
    PbDesign? active;
    if (candidate != null) {
      final check = await verifier.verify(candidate);
      if (check.ok) {
        active = check.design;
        note = note == 'nothing kept' ? 'the kept file' : '$note; the previous good file';
        if (!identical(candidate, file)) {
          // After a drop the last good file is the kept file again.
          await preferences.setString(DesignPrefs.file, jsonEncode(candidate.toJson()));
        } else if (good?.versionId != candidate.versionId && trying == null) {
          // A version this install hasn't run yet: on trial until 10 s after the first frame.
          trying = {'version_id': candidate.versionId, 'starts': 0};
          await preferences.setString(DesignPrefs.trying, jsonEncode(trying));
        }
      } else {
        note = 'discarded the kept v${candidate.version}: ${check.problem!.name}';
        await preferences.remove(DesignPrefs.file);
        await preferences.remove(DesignPrefs.trying);
        if (good?.versionId == candidate.versionId) await preferences.remove(DesignPrefs.good);
        trying = null;
      }
    }

    final runtime = DesignRuntime._(
      preferences,
      clock ?? DateTime.now,
      active ?? PbDesign.builtIn,
      source: source ?? HttpDesignSource(),
      verifier: verifier,
      installId: installId,
      appVersion: version,
      platform: os,
      startNote: note,
    );
    runtime._trying = trying;
    runtime._log('start: ${runtime._active.label} ($note)');
    return runtime;
  }

  static String get _appVersion => format.appVersion;

  static DesignEnvelope? _read(SharedPreferences prefs, String key) => DesignEnvelope.tryParse(_readJson(prefs, key));

  static Map<String, Object?>? _readJson(SharedPreferences prefs, String key) {
    final text = prefs.getString(key);
    if (text == null) return null;
    try {
      final value = jsonDecode(text);
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  final SharedPreferences _prefs;
  final DesignSource source;
  final DesignVerifier verifier;
  final DateTime Function() _clock;
  final String installId, appVersion, platform;

  /// How the design at start was chosen (debug logs and tests).
  final String startNote;

  PbDesign _active;
  PbDesign? _pending;
  Map<String, Object?>? _trying;
  Future<void>? _inFlight;
  DateTime? _backgroundSince;
  Timer? _trialTimer;
  bool _firstFrame = false;

  /// The design the app draws with now.
  PbDesign get active => _active;

  /// A design waiting for the next safe moment ([PbDesign.builtIn] for "back to the built-in design"); null if none.
  PbDesign? get pending => _pending;

  /// The version id on trial (crash guard), if any.
  String? get tryingVersionId => _trying?['version_id'] as String?;

  /// For a debug screen or log line: the active and waiting designs (nothing secret).
  String get status => 'design ${_active.label}${_pending != null ? ', next: ${_pending!.label}' : ''}';

  DateTime? get _lastRequest {
    final ms = _prefs.getInt(DesignPrefs.lastRequest);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Duration get _maxAge => Duration(seconds: _prefs.getInt(DesignPrefs.maxAge) ?? defaultMaxAge.inSeconds);

  /// Whether it's time to ask: at least [minimum] and the server's `max-age` since the last request.
  bool _due(Duration minimum) {
    final last = _lastRequest;
    final now = _clock();
    if (last == null || now.isBefore(last)) return true;
    return now.difference(last) >= (minimum > _maxAge ? minimum : _maxAge);
  }

  /// The first frame is on screen: start the trial clock of a newly applied version and ask the API (never blocking
  /// the frame).
  void firstFrameShown() {
    if (_firstFrame) return;
    _firstFrame = true;
    _startTrial();
    unawaited(fetch());
  }

  /// App lifecycle: remember when the app went to the background; on resume apply a waiting design after at least 30 s
  /// away, and ask again when the last request is more than 15 minutes old.
  void lifecycleChanged(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _backgroundSince ??= _clock();
      case AppLifecycleState.resumed:
        final since = _backgroundSince;
        _backgroundSince = null;
        if (since != null && _clock().difference(since) >= backgroundMinimum) applyPending();
        if (_due(resumeInterval)) unawaited(fetch());
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// Applies the waiting design now (a safe moment: the caller makes sure no screen is in use).
  void applyPending() {
    final next = _pending;
    if (next == null) return;
    _pending = null;
    _active = next;
    _log('applied ${next.label}');
    if (!next.isBuiltIn) {
      _trying = {'version_id': next.versionId, 'starts': 0};
      unawaited(_prefs.setString(DesignPrefs.trying, jsonEncode(_trying)));
      _startTrial();
    }
    notifyListeners();
  }

  void _startTrial() {
    if (_trying == null) return;
    _trialTimer?.cancel();
    _trialTimer = Timer(trialPeriod, _endTrial);
  }

  /// The trying version ran 10 s: it becomes the last good file.
  void _endTrial() {
    final id = tryingVersionId;
    if (id == null) return;
    _trying = null;
    unawaited(_prefs.remove(DesignPrefs.trying));
    final file = _read(_prefs, DesignPrefs.file);
    if (file != null && file.versionId == id) unawaited(_prefs.setString(DesignPrefs.good, jsonEncode(file.toJson())));
    _log('v${_active.version} ran 10 s: kept as the last good design');
  }

  /// Asks the API for this install's design ([force] ignores the request interval: debug tools and tests).
  Future<void> fetch({bool force = false}) {
    if (_inFlight != null) return _inFlight!;
    if (!force && !_due(Duration.zero)) return Future.value();
    if (parseAppVersion(appVersion) == null) {
      _log('not asking: the app version ("$appVersion") is unknown');
      return Future.value();
    }
    return _inFlight = _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    await _prefs.setInt(DesignPrefs.lastRequest, _clock().millisecondsSinceEpoch);
    final kept = _read(_prefs, DesignPrefs.file);
    final answer = await source.fetch(platform: platform, appVersion: appVersion, installId: installId, schema: newestDesignSchema, etag: kept?.etag);
    if (answer.maxAge != null) await _prefs.setInt(DesignPrefs.maxAge, answer.maxAge!.inSeconds);
    switch (answer.kind) {
      case DesignAnswerKind.notModified:
        _log('304: keeping ${kept != null ? 'v${kept.version}' : 'the built-in design'}');
      case DesignAnswerKind.noContent:
        // Nothing applies (a rollback to the built-in design, or this install isn't in any share).
        await _prefs.remove(DesignPrefs.file);
        await _prefs.remove(DesignPrefs.good);
        _wait(_active.isBuiltIn ? null : PbDesign.builtIn);
        _log('204: the built-in design${_pending != null ? ' at the next safe moment' : ''}');
      case DesignAnswerKind.failed:
        _log('no new design (${answer.reason}): keeping ${_active.label}');
      case DesignAnswerKind.file:
        final file = answer.file!;
        if (file.versionId == _prefs.getString(DesignPrefs.refused)) {
          _log('v${file.version} was dropped by the crash guard: refused until another version comes');
          return;
        }
        final check = await verifier.verify(file);
        if (!check.ok) {
          _log('discarded v${file.version}: ${check.problem!.name}${check.detail != null ? ' (${check.detail})' : ''}');
          return;
        }
        await _prefs.remove(DesignPrefs.refused);
        await _prefs.setString(DesignPrefs.file, jsonEncode(file.toJson()));
        _wait(file.versionId == _active.versionId ? null : check.design);
        _log('200: v${file.version} verified and kept${_pending != null ? '; applied at the next safe moment' : ''}');
    }
  }

  void _wait(PbDesign? design) {
    _pending = design;
    notifyListeners();
  }

  void _log(String message) {
    if (kDebugMode) debugPrint('[design] $message');
  }

  @override
  void dispose() {
    _trialTimer?.cancel();
    super.dispose();
  }
}

/// The running app's [DesignRuntime] (set in `main()`).
final designRuntimeProvider = Provider<DesignRuntime>((ref) => throw StateError('designRuntimeProvider is set in main() with the started DesignRuntime'));

/// Tells the [runtime] when the first frame is drawn and when the app goes to the background and comes back.
class DesignUpdates extends StatefulWidget {
  const DesignUpdates({super.key, required this.runtime, required this.child});
  final DesignRuntime runtime;
  final Widget child;

  @override
  State<DesignUpdates> createState() => _DesignUpdatesState();
}

class _DesignUpdatesState extends State<DesignUpdates> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.runtime.firstFrameShown());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => widget.runtime.lifecycleChanged(state);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
