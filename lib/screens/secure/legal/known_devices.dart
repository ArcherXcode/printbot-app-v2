import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/navigation.dart';
import '../../../core/sealed/sealed.dart';
import '../../../ui/dialogs.dart';
import '../../customer/orders/order_format.dart' show formatDateTimeOf;
import 'api.dart';

// The devices this phone has encrypted legal documents for. PrintBot's server says which devices an account or a shop
// has; whoever controlled that server could put one of their own on the list. So the phone remembers the keys it has
// seen and asks before a new one can open anything (docs/sealed-documents.md, "New devices").
// The web app does the same: reactPrintbotDashboard/src/modules/sealed/known-devices.ts.

/// Whose devices: this account's own, a shop's, or the customer's of one document (a shop isn't told who that is).
abstract final class DeviceParty {
  static const own = 'own';
  static String shop(String vendorId) => 'shop:$vendorId';
  static String customerOf(String fileId) => 'file:$fileId';
}

/// Both public keys: a device whose keys were swapped is a new device, whatever its id and name say.
String _keysOf(SecureDevice device) => '${device.boxPublicKey}|${device.signPublicKey}';

/// The keys seen, by party. Pure: [KnownDeviceStore] reads and writes it.
class KnownDevices {
  KnownDevices([Map<String, List<String>>? parties])
      : _parties = {...?parties},
        _lost = false;

  /// What was remembered can't be read: everyone is asked about again, instead of everyone being let in.
  KnownDevices.lost()
      : _parties = {},
        _lost = true;

  factory KnownDevices.parse(String? raw) {
    if (raw == null || raw.isEmpty) return KnownDevices();
    final data = jsonDecode(raw);
    if (data is! Map) throw const FormatException('known devices');
    return KnownDevices({
      for (final MapEntry(:key, :value) in data.entries)
        if (value is List) '$key': value.whereType<String>().toList(),
    });
  }

  /// A shop meets a new customer with every document; the oldest go first.
  static const maxParties = 300;
  final Map<String, List<String>> _parties;
  final bool _lost;

  bool hasMet(String party) => _lost || _parties.containsKey(party);

  /// The devices this phone hasn't seen. None the first time: there is nothing to compare them with yet.
  List<SecureDevice> newOnes(String party, List<SecureDevice> devices) {
    if (!hasMet(party)) return const [];
    final known = _parties[party] ?? const <String>[];
    return devices.where((device) => !known.contains(_keysOf(device))).toList();
  }

  /// Whether a version signed with this key comes from a device seen before (true at the first meeting).
  bool knowsAuthor(String party, String signPublicKey) => !hasMet(party) || (_parties[party] ?? const []).any((keys) => keys.endsWith('|$signPublicKey'));

  void remember(String party, List<SecureDevice> devices) {
    final known = _parties.remove(party) ?? <String>[];
    _parties[party] = {...known, for (final device in devices) _keysOf(device)}.toList();
    while (_parties.length > maxParties) {
      _parties.remove(_parties.keys.firstWhere((name) => name != DeviceParty.own));
    }
  }

  String toJson() => jsonEncode(_parties);
}

class KnownDeviceStore {
  const KnownDeviceStore([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  static String storageKey(String userId) => 'printbot.known-devices.${userId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}';

  Future<KnownDevices> read(String userId) async {
    try {
      return KnownDevices.parse(await _storage.read(key: storageKey(userId)));
    } catch (_) {
      return KnownDevices.lost();
    }
  }

  Future<void> write(String userId, KnownDevices known) => _storage.write(key: storageKey(userId), value: known.toJson());
  Future<void> delete(String userId) => _storage.delete(key: storageKey(userId));
}

final knownDeviceStoreProvider = Provider<KnownDeviceStore>((ref) => const KnownDeviceStore());

enum DeviceOwner { you, shop, customer }

/// New devices of one side, waiting for an answer.
class NewDevices {
  const NewDevices({required this.owner, required this.devices, this.shopName});
  final DeviceOwner owner;
  final List<SecureDevice> devices;
  final String? shopName;
}

/// The question's words: what will happen, how to check, and what to do if it isn't right.
Future<({String title, String message})> newDevicesQuestion(NewDevices waiting) async {
  final many = waiting.devices.length > 1;
  final shop = waiting.shopName?.trim().isNotEmpty ?? false ? waiting.shopName!.trim() : 'The shop';
  final lines = <String>[];
  for (final device in waiting.devices) {
    final added = formatDateTimeOf(device.createdAt);
    // Worked out here from the key itself, never the code the server sent.
    lines.add('“${device.label}”${added != null ? ', added $added' : ''}\nCode ${await fingerprint(device.boxPublicKey)}');
  }
  final can = '${many ? 'They' : 'It'} will be able to open this document.';
  final list = lines.join('\n\n');
  return switch (waiting.owner) {
    DeviceOwner.you => (
        title: many ? 'Allow your new devices?' : 'Allow your new device?',
        message: "$list\n\n$can If you didn't add ${many ? 'them' : 'it'}, don't allow ${many ? 'them' : 'it'}: go to Secure devices, remove ${many ? 'them' : 'it'}, and change your password.",
      ),
    DeviceOwner.shop => (
        title: '$shop has ${many ? 'new devices' : 'a new device'}',
        message: '$list\n\n$can Shops do get new phones and computers. If you are not sure, call the shop and compare the code with the one in its Secure devices.',
      ),
    DeviceOwner.customer => (
        title: 'The customer has ${many ? 'new devices' : 'a new device'}',
        message: '$list\n\n$can If you are not sure, call the customer and compare the code with the one in their Secure devices.',
      ),
  };
}

/// Asks whether these devices may open the document; false when nobody can be asked. Tests replace it.
typedef AskAboutDevices = Future<bool> Function(NewDevices waiting);

final askAboutDevicesProvider = Provider<AskAboutDevices>((ref) => (waiting) async {
      final question = await newDevicesQuestion(waiting);
      final BuildContext? context = rootNavigatorKey.currentContext;
      if (context == null || !context.mounted) return false;
      return confirmAction(context, title: question.title, message: question.message, confirmLabel: 'Allow', cancelLabel: "Don't allow");
    });
