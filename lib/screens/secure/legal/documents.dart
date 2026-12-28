import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/sealed/sealed.dart';
import '../../../features/orders/orders_data.dart' as customer_orders;
import '../../vendor/data/vendor_api.dart' as vendor;
import 'api.dart';
import 'devices.dart';
import 'known_devices.dart';

// expoPrintbotApp lib/legal-docs/documents.ts: saving, opening and sharing legal documents on this device.

enum LegalDocErrorCode {
  deviceNotSetUp('DEVICE_NOT_SET_UP'),
  noKey('NO_KEY'),
  badSignature('BAD_SIGNATURE'),
  cannotDecrypt('CANNOT_DECRYPT'),
  versionConflict('VERSION_CONFLICT'),
  tooManyPages('TOO_MANY_PAGES'),
  locked('LOCKED'),
  shopNotReady('SHOP_NOT_READY'),
  recipientsChanged('RECIPIENTS_CHANGED'),
  notAllowed('NOT_ALLOWED'),
  notFound('NOT_FOUND'),
  tooLarge('TOO_LARGE'),
  failed('FAILED');

  const LegalDocErrorCode(this.wire);
  final String wire;
}

/// A legal-document problem with a plain sentence for the person (never any document content).
class LegalDocError implements Exception {
  const LegalDocError(this.code, this.message);
  final LegalDocErrorCode code;
  final String message;

  @override
  String toString() => 'LegalDocError(${code.wire}): $message';
}

abstract final class LegalCopy {
  static const notSetUp = 'Set up this phone for secure documents first. It only takes your password.';
  static const noKey =
      "This phone was set up after this version was saved, so it doesn't have a key yet. Open the document once on a device that has one (another phone or the web app) and allow this phone when it asks.";
  static const badSignature = "This document couldn't be verified, so it wasn't opened. It may have been changed outside PrintBot.";
  static const cannotDecrypt = "This phone's key doesn't open this document. Open it on another of your devices.";
  static const recipientsChanged = 'The devices that can open this document changed while saving. Try again.';
  static const notAllowed =
      "Nothing was saved, because a new device wasn't allowed to open the document. If it's on your account, remove it in Secure devices and change your password. If it's the other side's, call them and compare its code.";
  static const notFound = "This document isn't available any more. Legal documents are deleted after 24 hours.";
  static const tooLarge = 'Legal documents must be smaller than 20 MB.';
}

/// Turns an API or crypto failure into a [LegalDocError]. [onDeviceNotSetUp] refreshes the device overview.
LegalDocError toLegalDocError(Object error, {void Function()? onDeviceNotSetUp}) {
  if (error is LegalDocError) return error;
  if (error is SealedDocumentError) {
    if (error.code == SealedErrorCode.badSignature) return const LegalDocError(LegalDocErrorCode.badSignature, LegalCopy.badSignature);
    if (error.code == SealedErrorCode.cannotDecrypt) return const LegalDocError(LegalDocErrorCode.cannotDecrypt, LegalCopy.cannotDecrypt);
    return const LegalDocError(LegalDocErrorCode.failed, "This document couldn't be opened.");
  }
  final mapped = asApiError(error);
  switch (mapped.reason) {
    case 'DEVICE_NOT_SET_UP':
      onDeviceNotSetUp?.call();
      return const LegalDocError(LegalDocErrorCode.deviceNotSetUp, LegalCopy.notSetUp);
    case 'BAD_SIGNATURE':
      return const LegalDocError(LegalDocErrorCode.badSignature, 'The document couldn\'t be signed by this phone. Set up this phone again and retry.');
    case 'VERSION_CONFLICT':
      return LegalDocError(LegalDocErrorCode.versionConflict, mapped.message);
    case 'TOO_MANY_PAGES':
      return LegalDocError(LegalDocErrorCode.tooManyPages, mapped.message);
    case 'LOCKED':
      return LegalDocError(LegalDocErrorCode.locked, mapped.message);
    case 'SHOP_NOT_READY':
      return LegalDocError(LegalDocErrorCode.shopNotReady, mapped.message);
    case 'RECIPIENTS_CHANGED':
      return const LegalDocError(LegalDocErrorCode.recipientsChanged, LegalCopy.recipientsChanged);
  }
  if (mapped.status == 404) return const LegalDocError(LegalDocErrorCode.notFound, LegalCopy.notFound);
  if (mapped.status == 413) return const LegalDocError(LegalDocErrorCode.tooLarge, LegalCopy.tooLarge);
  return LegalDocError(LegalDocErrorCode.failed, mapped.message);
}

List<Recipient> recipientsOf(SealedRecipients list) => [
      for (final device in [...list.customerDevices, ...list.shopDevices]) Recipient(id: device.id, boxPublicKey: device.boxPublicKey),
    ];

// The encryption runs on a background isolate (the Expo app runs it on the JS thread after letting a spinner paint).
// Top-level, so the closures sent to the isolate capture nothing but their arguments.
Future<SealedVersion> _sealInBackground(String fileId, int version, SealedDocument document, int pageCount, DeviceIdentity author, List<Recipient> recipients) =>
    Isolate.run(() => sealDocument(fileId: fileId, version: version, document: document, pageCount: pageCount, author: author, recipients: recipients));

Future<OpenedVersion> _openInBackground(String fileId, SealedContent content, String authorSignPublicKey, WrappedKey key, DeviceIdentity device) {
  final version = content.version, kind = content.kind, pageCount = content.pageCount;
  final nonce = content.nonce, ciphertext = content.ciphertext, signature = content.signature;
  return Isolate.run(() => openDocument(
        fileId: fileId,
        version: version,
        kind: kind,
        pageCount: pageCount,
        nonce: nonce,
        ciphertext: ciphertext,
        signature: signature,
        authorSignPublicKey: authorSignPublicKey,
        key: key,
        device: device,
      ));
}

Future<List<WrappedKey>> _shareInBackground(String fileId, int version, Uint8List contentKey, List<Recipient> targets) =>
    Isolate.run(() => shareWithDevices(fileId, version, contentKey, targets));

class OpenedDocument {
  const OpenedDocument({required this.fileId, required this.version, required this.kind, required this.pageCount, required this.document, this.savedBy, required this.file});
  final String fileId;
  final int version;
  final SealedKind kind;
  final int pageCount;
  final SealedDocument document;

  /// Who saved this version: their side and device name (checked by its signature).
  final ({SealedSide side, String deviceLabel, bool thisDevice, bool newDevice})? savedBy;
  final SealedFile file;
}

/// Saving and opening legal documents for the signed-in account on this device.
class LegalDocs {
  LegalDocs(this.ref);
  final Ref ref;

  SealedApi get _api => ref.read(sealedApiProvider);

  LegalDocError _deviceNotSetUp() {
    ref.invalidate(deviceOverviewProvider);
    return const LegalDocError(LegalDocErrorCode.deviceNotSetUp, LegalCopy.notSetUp);
  }

  LegalDocError mapError(Object error) => toLegalDocError(error, onDeviceNotSetUp: () => ref.invalidate(deviceOverviewProvider));

  /// This device's secret keys, for sealing and opening. Never cached, logged or sent anywhere.
  Future<DeviceIdentity> _thisDevice() async {
    final accountId = currentAccountId(ref);
    final stored = accountId == null ? null : await ref.read(legalKeystoreProvider).read(accountId);
    if (stored == null) throw _deviceNotSetUp();
    return stored.identity;
  }

  /// One question at a time: two documents opened together don't ask twice about the same device.
  Future<void> _asking = Future.value();

  Future<Set<String>> _refused(SealedRecipients list, {required String thisDevice, required String party, bool Function(SecureDevice device)? among}) {
    final answer = _asking.then((_) => _askAbout(list, thisDevice: thisDevice, party: party, among: among));
    _asking = answer.then<void>((_) {}, onError: (_) {});
    return answer;
  }

  /// Every device a document goes to passes here. Those this phone has seen, and everyone the first time, are fine; for
  /// a new one it asks. Returns the ones that weren't allowed.
  Future<Set<String>> _askAbout(SealedRecipients list, {required String thisDevice, required String party, bool Function(SecureDevice device)? among}) async {
    final accountId = currentAccountId(ref);
    if (accountId == null) throw _deviceNotSetUp();
    final store = ref.read(knownDeviceStoreProvider);
    final known = await store.read(accountId);
    final mine = list.customerDevices.any((device) => device.id == thisDevice);
    final sides = [
      (party: DeviceParty.own, owner: DeviceOwner.you, devices: mine ? list.customerDevices : list.shopDevices),
      (party: party, owner: mine ? DeviceOwner.shop : DeviceOwner.customer, devices: mine ? list.shopDevices : list.customerDevices),
    ];
    final refused = <String>{};
    var changed = false;
    for (final side in sides) {
      final fresh = known.newOnes(side.party, side.devices).where((device) => device.id != thisDevice && (among == null || among(device))).toList();
      if (fresh.isNotEmpty && !await ref.read(askAboutDevicesProvider)(NewDevices(owner: side.owner, devices: fresh, shopName: list.vendorName))) {
        refused.addAll(fresh.map((device) => device.id));
        continue;
      }
      if (fresh.isEmpty && known.hasMet(side.party)) continue;
      known.remember(side.party, known.hasMet(side.party) ? fresh : side.devices);
      changed = true;
    }
    if (changed) await store.write(accountId, known);
    return refused;
  }

  Future<void> _allowed(SealedRecipients list, {required String thisDevice, required String party}) async {
    if ((await _refused(list, thisDevice: thisDevice, party: party)).isNotEmpty) throw const LegalDocError(LegalDocErrorCode.notAllowed, LegalCopy.notAllowed);
  }

  /// The other side of a document, as [KnownDevices] files it.
  String _otherSide(SealedRecipients list, String fileId, String thisDevice) =>
      list.customerDevices.any((device) => device.id == thisDevice) ? DeviceParty.shop(list.vendorId ?? fileId) : DeviceParty.customerOf(fileId);

  void _afterSave(SealedFile file) {
    ref.invalidate(legalFileProvider(file.fileId));
    ref.invalidate(customer_orders.sealedFileProvider(file.fileId));
    ref.invalidate(vendor.sealedFileProvider(file.fileId));
    if (file.orderId != null) ref.invalidate(customer_orders.orderDetailProvider(file.orderId!));
  }

  /// Saves a new legal document for a shop: sealed for every device of the customer and of the shop, signed by this
  /// device. If the devices change between listing and saving (`RECIPIENTS_CHANGED`), it lists them again once.
  Future<SealedFile> saveNewDocument({required String vendorId, required SealedDocument document, required int pageCount}) async {
    final author = await _thisDevice();
    final fileId = newDocumentId();
    for (var attempt = 0;; attempt++) {
      try {
        final recipients = await _api.getNewDocumentRecipients(vendorId);
        if (!recipients.customerDevices.any((device) => device.id == author.id)) throw _deviceNotSetUp();
        await _allowed(recipients, thisDevice: author.id, party: DeviceParty.shop(vendorId));
        final version = await _sealInBackground(fileId, 1, document, pageCount, author, recipientsOf(recipients));
        final file = await _api.createSealedFile(fileId, vendorId, version);
        _afterSave(file);
        return file;
      } catch (error) {
        final mapped = mapError(error);
        if (mapped.code == LegalDocErrorCode.recipientsChanged && attempt == 0) continue;
        throw mapped;
      }
    }
  }

  /// Saves the next version (`base + 1`) of a document; `VERSION_CONFLICT` means someone saved in between.
  Future<SealedFile> saveNewVersion({required String fileId, required int baseVersion, required SealedDocument document, required int pageCount}) async {
    final author = await _thisDevice();
    for (var attempt = 0;; attempt++) {
      try {
        final recipients = await _api.getSealedFileRecipients(fileId);
        await _allowed(recipients, thisDevice: author.id, party: _otherSide(recipients, fileId, author.id));
        final version = await _sealInBackground(fileId, baseVersion + 1, document, pageCount, author, recipientsOf(recipients));
        final file = await _api.updateSealedFile(fileId, baseVersion, version);
        _afterSave(file);
        return file;
      } catch (error) {
        final mapped = mapError(error);
        if (mapped.code == LegalDocErrorCode.recipientsChanged && attempt == 0) continue;
        throw mapped;
      }
    }
  }

  /// Downloads, verifies and decrypts the current version on this device. Then shares it with devices of either side
  /// that were set up after it was saved (they can't open it until a device with a key does this), asking first about
  /// those this phone hasn't seen.
  Future<OpenedDocument> openLegalDocument(String fileId) async {
    final device = await _thisDevice();
    try {
      // Both at once (Promise.all); the file's error, if any, is raised when it's awaited.
      final loadingFile = _api.getSealedFile(fileId)..ignore();
      final loadingRecipients = _api.getSealedFileRecipients(fileId)..ignore();
      final content = await _api.getSealedContent(fileId, device.id);
      final file = await loadingFile;
      final key = content.key;
      final author = content.authorDevice;
      if (key == null) throw const LegalDocError(LegalDocErrorCode.noKey, LegalCopy.noKey);
      if (author == null) throw const LegalDocError(LegalDocErrorCode.badSignature, LegalCopy.badSignature);
      final opened = await _openInBackground(fileId, content, author.signPublicKey, key, device);
      final recipients = await loadingRecipients;
      final party = author.owner == _sideOf(recipients, device.id) ? DeviceParty.own : _otherSide(recipients, fileId, device.id);
      final accountId = currentAccountId(ref);
      final known = accountId == null ? KnownDevices() : await ref.read(knownDeviceStoreProvider).read(accountId);
      final newAuthor = author.id != device.id && !known.knowsAuthor(party, author.signPublicKey);
      unawaited(_shareWithNewDevices(fileId, content.version, opened.contentKey, recipients, device.id, content.missingKeyDeviceIds ?? file.missingKeyDeviceIds));
      return OpenedDocument(
        fileId: fileId,
        version: content.version,
        kind: content.kind,
        pageCount: content.pageCount,
        document: opened.document,
        savedBy: (side: author.owner, deviceLabel: author.label, thisDevice: author.id == device.id, newDevice: newAuthor),
        file: file,
      );
    } catch (error) {
      throw mapError(error);
    }
  }

  SealedSide _sideOf(SealedRecipients list, String deviceId) => list.customerDevices.any((device) => device.id == deviceId) ? 'customer' : 'shop';

  /// Devices turned down while the app runs: not asked about again with every opening.
  final _turnedDown = <String>{};

  Future<void> _shareWithNewDevices(String fileId, int version, Uint8List contentKey, SealedRecipients recipients, String thisDevice, List<String> missing) async {
    try {
      final wanted = missing.toSet().difference(_turnedDown);
      final refused = await _refused(recipients, thisDevice: thisDevice, party: _otherSide(recipients, fileId, thisDevice), among: (device) => wanted.contains(device.id));
      _turnedDown.addAll(refused);
      wanted.removeAll(refused);
      final targets = recipientsOf(recipients).where((recipient) => wanted.contains(recipient.id)).toList();
      if (targets.isEmpty) return;
      final keys = await _shareInBackground(fileId, version, contentKey, targets);
      await _api.addSealedKeys(fileId, version: version, keys: keys);
      ref.invalidate(legalFileProvider(fileId));
    } catch (_) {
      // Best effort: the next time a device with a key opens it, it tries again.
    } finally {
      contentKey.fillRange(0, contentKey.length, 0);
    }
  }

  /// Replaces an uploaded PDF with a newly picked one, as the document's next version (PDFs are edited by replacing
  /// them). Uses the latest version as the base, so it replaces whatever is there now.
  Future<SealedFile> replaceLegalPdf(String fileId, ({String name, Uint8List bytes, int pageCount}) picked) async {
    try {
      final current = await _api.getSealedFile(fileId);
      if (current.kind != SealedKind.pdf) throw const LegalDocError(LegalDocErrorCode.failed, 'This is a written document. Edit it instead of replacing it.');
      if (!current.canEdit) throw LegalDocError(LegalDocErrorCode.locked, current.lockReason ?? "This document can't be changed now.");
      final paid = current.paidPages;
      if (paid != null && picked.pageCount > paid) {
        throw LegalDocError(
          LegalDocErrorCode.tooManyPages,
          'The order was paid for $paid ${paid == 1 ? 'page' : 'pages'}, and this PDF has ${picked.pageCount}. Pick a PDF with $paid or fewer.',
        );
      }
      return await saveNewVersion(
        fileId: fileId,
        baseVersion: current.version,
        document: PdfDocument(name: picked.name, bytes: picked.bytes),
        pageCount: picked.pageCount,
      );
    } catch (error) {
      throw mapError(error);
    }
  }

  /// `DELETE /sealed-files/:id`, best effort (a draft nobody ordered).
  Future<void> deleteQuietly(String fileId) async {
    try {
      await _api.deleteSealedFile(fileId);
    } catch (_) {}
  }
}

final legalDocsProvider = Provider<LegalDocs>((ref) => LegalDocs(ref));
