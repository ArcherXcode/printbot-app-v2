import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/config.dart';
import '../../core/format.dart' show appBuildNumber;

/// Updating the app from inside it (Settings → App version), for the Android app from printbot.cloud: a small file on the
/// download server names the newest version; the APK for this phone's processor is downloaded, its SHA-256 checked, and
/// handed to Android, which asks the person and refuses anything not signed with PrintBot's key. An app from a store
/// has no permission to install packages (android/app/build.gradle.kts), so there the store updates it and none of this
/// shows.
const updateChannel = MethodChannel('cloud.printbot.app/update');

class UpdateFile {
  const UpdateFile({required this.url, required this.size, required this.sha256});
  final Uri url;
  final int size;
  final String sha256;
}

/// `latest.json` (nestPrintbotBackend infra/oracle/deploy/announce-update.sh).
class AppUpdate {
  const AppUpdate({required this.version, required this.build, this.notes = const [], required this.files});

  /// Null unless it is complete: every file on the same server as [source], over https, with its checksum.
  static AppUpdate? tryParse(Object? json, Uri source) {
    if (json is! Map || json['version'] is! String || json['build'] is! int || json['files'] is! Map) return null;
    final files = <String, UpdateFile>{};
    for (final entry in (json['files'] as Map).entries) {
      final file = entry.value;
      if (file is! Map || file['url'] is! String || file['size'] is! int || file['sha256'] is! String) return null;
      final url = Uri.tryParse(file['url'] as String);
      final sum = (file['sha256'] as String).toLowerCase();
      if (url == null || url.scheme != source.scheme || url.host != source.host || url.port != source.port || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sum)) return null;
      files['${entry.key}'] = UpdateFile(url: url, size: file['size'] as int, sha256: sum);
    }
    final notes = json['notes'];
    return AppUpdate(version: json['version'] as String, build: json['build'] as int, notes: notes is List ? notes.whereType<String>().toList() : const [], files: files);
  }

  final String version;
  final int build;
  final List<String> notes;

  /// By Android's processor names (arm64-v8a, armeabi-v7a).
  final Map<String, UpdateFile> files;
}

enum UpdatePhase { unsupported, idle, checking, current, available, downloading, permission, installing, failed }

class UpdateState {
  const UpdateState(this.phase, {this.update, this.file, this.progress = 0, this.error});
  final UpdatePhase phase;
  final AppUpdate? update;
  final UpdateFile? file;
  final double progress;
  final String? error;

  UpdateState to(UpdatePhase phase, {double progress = 0, String? error}) => UpdateState(phase, update: update, file: file, progress: progress, error: error);
}

/// Tests replace the network and the build number.
final updateHttpProvider = Provider<Dio>((ref) => Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 60))));
final installedBuildProvider = Provider<int?>((ref) => int.tryParse(appBuildNumber));

class AppUpdateController extends Notifier<UpdateState> {
  List<String> _abis = const [];
  File? _apk;
  String? _apkSum;
  DateTime? _checkedAt;
  CancelToken? _cancel;

  @override
  UpdateState build() {
    ref.onDispose(() => _cancel?.cancel());
    return const UpdateState(UpdatePhase.idle);
  }

  /// Asks the server for the newest version, at most once an hour unless [force].
  Future<void> check({bool force = false}) async {
    if (const {UpdatePhase.checking, UpdatePhase.downloading, UpdatePhase.permission, UpdatePhase.installing}.contains(state.phase)) return;
    if (!force && _checkedAt != null && DateTime.now().difference(_checkedAt!) < const Duration(hours: 1)) return;
    final installed = ref.read(installedBuildProvider);
    final Map<Object?, Object?>? phone;
    try {
      phone = await updateChannel.invokeMapMethod<Object?, Object?>('info');
    } catch (_) {
      if (ref.mounted) state = const UpdateState(UpdatePhase.unsupported);
      return;
    }
    if (!ref.mounted) return;
    if (installed == null || phone?['supported'] != true) {
      state = const UpdateState(UpdatePhase.unsupported);
      return;
    }
    _abis = [for (final abi in (phone!['abis'] as List?) ?? const []) '$abi'];
    state = const UpdateState(UpdatePhase.checking);
    try {
      final source = Uri.parse(AppConfig.updatesUrl);
      final response = await ref.read(updateHttpProvider).getUri<String>(source, options: Options(responseType: ResponseType.plain, headers: {'cache-control': 'no-cache'}));
      final update = AppUpdate.tryParse(jsonDecode(response.data ?? ''), source);
      if (!ref.mounted) return;
      if (update == null) throw const FormatException('latest.json');
      _checkedAt = DateTime.now();
      final file = _abis.map((abi) => update.files[abi]).nonNulls.firstOrNull;
      // A newer version than the one already downloaded: that download is of no use.
      if (file?.sha256 != _apkSum) _apk = null;
      state = update.build > installed && file != null ? UpdateState(UpdatePhase.available, update: update, file: file) : const UpdateState(UpdatePhase.current);
    } catch (error) {
      if (!ref.mounted) return;
      // Nothing announced yet: this is the newest.
      final missing = error is DioException && error.response?.statusCode == 404;
      state = missing ? const UpdateState(UpdatePhase.current) : const UpdateState(UpdatePhase.failed, error: "Couldn't check for updates. Check your connection and try again.");
    }
  }

  /// Downloads the APK (once), checks it and opens Android's installer.
  Future<void> install() async {
    final file = state.file;
    if (file == null || state.phase == UpdatePhase.downloading || state.phase == UpdatePhase.installing) return;
    try {
      final apk = _apk ?? await _download(file);
      if (!ref.mounted || apk == null) return;
      _apk = apk;
      _apkSum = file.sha256;
      if (await updateChannel.invokeMethod<bool>('canInstall') != true) {
        if (ref.mounted) state = state.to(UpdatePhase.permission);
        return;
      }
      await updateChannel.invokeMethod<void>('install', {'path': apk.path});
      if (ref.mounted) state = state.to(UpdatePhase.installing);
    } on DioException {
      if (ref.mounted) state = state.to(UpdatePhase.failed, error: "The download didn't finish. Check your connection and try again.");
    } catch (_) {
      _apk = null;
      if (ref.mounted) state = state.to(UpdatePhase.failed, error: "The update couldn't be opened. Try again, or get it from printbot.cloud.");
    }
  }

  Future<File?> _download(UpdateFile file) async {
    state = state.to(UpdatePhase.downloading);
    final folder = Directory('${(await getTemporaryDirectory()).path}/updates');
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    folder.createSync(recursive: true);
    final target = File('${folder.path}/printbot.apk');
    final cancel = _cancel = CancelToken();
    try {
      await ref.read(updateHttpProvider).downloadUri(file.url, target.path, cancelToken: cancel, onReceiveProgress: (got, _) {
        final progress = (got / file.size).clamp(0.0, 1.0);
        // A step at a time: the bar, not every packet.
        if (ref.mounted && state.phase == UpdatePhase.downloading && progress - state.progress >= 0.01) state = state.to(UpdatePhase.downloading, progress: progress);
      });
    } on DioException catch (error) {
      if (!CancelToken.isCancel(error)) rethrow;
      if (ref.mounted) state = state.to(UpdatePhase.available);
      return null;
    }
    final sum = await sha256.bind(target.openRead()).first;
    if ('$sum' != file.sha256) {
      target.deleteSync();
      throw const FormatException('checksum');
    }
    return target;
  }

  void cancelDownload() => _cancel?.cancel();

  /// Android's "Install unknown apps" switch for PrintBot.
  Future<void> openPermission() async => updateChannel.invokeMethod<void>('openPermission');

  /// Back in the app: from the permission page it goes on; from the installer without updating, it can be tried again.
  Future<void> resumed() async {
    if (state.phase == UpdatePhase.installing) state = state.to(UpdatePhase.available);
    if (state.phase == UpdatePhase.permission && await updateChannel.invokeMethod<bool>('canInstall') == true) await install();
  }
}

final appUpdateProvider = NotifierProvider<AppUpdateController, UpdateState>(AppUpdateController.new);
