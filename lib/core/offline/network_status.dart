import 'dart:async';
import 'dart:io' show Platform;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether PrintBot can be reached: every API answer says yes, every request that fails without one (no connection,
/// timed out) says no, and the phone's own network state says no as soon as it drops (connectivity_plus). Back
/// online once the phone has a network again and a request gets an answer (OfflineWatcher asks `/health`).
@immutable
class NetworkStatus {
  const NetworkStatus({this.reachable = true, this.deviceOffline = false, this.since});

  /// The last request got an answer (or none has failed yet).
  final bool reachable;

  /// The phone reports no network at all (Wi-Fi and mobile data off, flight mode).
  final bool deviceOffline;

  /// When the app went offline.
  final DateTime? since;

  bool get online => reachable && !deviceOffline;
  bool get offline => !online;

  @override
  bool operator ==(Object other) => other is NetworkStatus && other.reachable == reachable && other.deviceOffline == deviceOffline;

  @override
  int get hashCode => Object.hash(reachable, deviceOffline);
}

class NetworkStatusController extends Notifier<NetworkStatus> {
  @override
  NetworkStatus build() => const NetworkStatus();

  /// From the API client: a request got an answer ([reachable]) or failed without one.
  void report(bool reachable) {
    if (reachable) {
      // An answer means the phone has a network, whatever it said last.
      if (!state.reachable || state.deviceOffline) state = const NetworkStatus();
    } else if (state.reachable) {
      state = NetworkStatus(reachable: false, deviceOffline: state.deviceOffline, since: state.since ?? DateTime.now());
    }
  }

  /// From the phone's network state.
  void device(bool connected) {
    if (connected == !state.deviceOffline) return;
    state = connected
        ? NetworkStatus(reachable: state.reachable, since: state.reachable ? null : state.since)
        : NetworkStatus(reachable: state.reachable, deviceOffline: true, since: state.since ?? DateTime.now());
  }
}

final networkStatusProvider = NotifierProvider<NetworkStatusController, NetworkStatus>(NetworkStatusController.new);

/// The phone's network state (connectivity_plus): connected when any interface is up.
abstract interface class ConnectivitySource {
  Future<bool> connected();
  Stream<bool> get changes;
}

class PhoneConnectivity implements ConnectivitySource {
  PhoneConnectivity([Connectivity? connectivity]) : _connectivity = connectivity ?? Connectivity();
  final Connectivity _connectivity;

  static bool _any(List<ConnectivityResult> results) => results.any((result) => result != ConnectivityResult.none);

  @override
  Future<bool> connected() async => _any(await _connectivity.checkConnectivity());

  @override
  Stream<bool> get changes => _connectivity.onConnectivityChanged.map(_any).distinct();
}

/// Phones watch their network; elsewhere (unit tests on a computer) only API answers count.
final connectivitySourceProvider = Provider<ConnectivitySource?>((ref) {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) return PhoneConnectivity();
  return null;
});
