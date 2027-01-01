import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/json.dart';
import '../../../core/offline/network_status.dart';
import '../../../core/preferences.dart';
import '../../../core/print/printer.dart';
import '../../../features/offline/offline.dart' show refuseOffline;
import '../../../features/orders/common.dart';
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import 'label.dart';

/// The shop's label printer and label size. Off until it is known.
class LabelSettingsController extends AsyncNotifier<LabelSettings> {
  @override
  Future<LabelSettings> build() => ref.watch(vendorApiProvider).labelSettings();

  /// Shows the change at once and takes it back when the server refuses it.
  Future<bool> save(LabelSettings next) async {
    final before = state;
    state = AsyncData(next);
    try {
      final saved = await ref.read(vendorApiProvider).saveLabelSettings(next);
      if (ref.mounted) state = AsyncData(saved);
      return true;
    } catch (error) {
      if (ref.mounted) state = before;
      toastApiError(error);
      return false;
    }
  }
}

final labelSettingsProvider = AsyncNotifierProvider<LabelSettingsController, LabelSettings>(LabelSettingsController.new, retry: vendorRetry);

/// Whether this phone opens its print screen when an order is marked ready. Kept on the phone: in many shops the label
/// printer is on the computer, and the phone should stay quiet there.
class LabelAfterReady extends Notifier<bool> {
  static const _key = 'printbot.label_after_ready';

  @override
  bool build() => ref.read(preferencesProvider).getBool(_key) ?? false;

  void set(bool on) {
    state = on;
    ref.read(preferencesProvider).setBool(_key, on).ignore();
  }
}

final labelAfterReadyProvider = NotifierProvider<LabelAfterReady, bool>(LabelAfterReady.new);

/// Ready orders whose package has no sticker yet.
List<String> ordersWithoutLabel(List<Json> ready) =>
    [for (final order in ready) if (asString(order['pickup_otp']) != null && asString(order['label_printed_at']) == null) '${order['id']}'];

bool _busy = false;

/// Prints the labels of these orders on Android's print screen. The orders are read again first, so a label never has
/// a code the customer has replaced, and are marked as labelled once the job is on its way.
Future<void> printLabels(ProviderContainer container, List<String> orderIds) => _once(container, 'Printing a label', orderIds, (settings, ready) async {
      final labels = [for (final entry in ready) entry.label];
      final one = labels.length == 1;
      return printPdf(
        await labelsPdf(labels, settings),
        name: one ? 'PrintBot label ${labels.single.ref}' : 'PrintBot labels',
        widthMm: settings.widthMm,
        heightMm: settings.heightMm,
        pages: labels.length,
      );
    }, done: (refs) => refs.length == 1 ? 'Label for ${refs.single} sent to the printer' : '${refs.length} labels sent to the printer');

/// The label as a picture, for a label printer that only prints from its own app.
Future<void> shareLabel(ProviderContainer container, String orderId) => _once(container, 'Sharing a label', [orderId], (settings, ready) async {
      final label = ready.single.label;
      // A file of its own: a picture from memory has no name on a phone, and can't be shared. The share keeps its copy.
      final file = File('${(await getTemporaryDirectory()).path}/label-${label.ref.replaceAll('#', '')}.png');
      await file.writeAsBytes(await labelPng(label, settings));
      try {
        final result = await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'image/png')], title: 'Label ${label.ref}'));
        return result.status == ShareResultStatus.success;
      } finally {
        await file.delete().catchError((Object _) => file);
      }
    }, done: (refs) => 'Label for ${refs.single} shared');

/// A label with made-up details, to check the printer and the size.
Future<void> printTestLabel(LabelSettings settings) async {
  try {
    await printPdf(await labelsPdf(const [LabelContent.sample], settings), name: 'PrintBot test label', widthMm: settings.widthMm, heightMm: settings.heightMm);
  } on PlatformException catch (error) {
    _failed(error);
  } on MissingPluginException {
    Toasts.error("This phone can't print");
  }
}

void _failed(PlatformException error) => error.code == 'NO_PRINTING'
    ? Toasts.error("This phone can't print", description: 'Use “Share label” and print it from your label printer’s app.')
    : Toasts.error("The label didn't print", description: 'Check the printer and try again.');

Future<void> _once(
  ProviderContainer container,
  String action,
  List<String> orderIds,
  Future<bool> Function(LabelSettings settings, List<({String id, LabelContent label})> ready) run, {
  required String Function(List<String> refs) done,
}) async {
  if (_busy || orderIds.isEmpty || refuseOffline(container.read(networkStatusProvider), action)) return;
  _busy = true;
  final api = container.read(vendorApiProvider);
  try {
    final settings = await container.read(labelSettingsProvider.future);
    final orders = await Future.wait([for (final id in orderIds) api.order(id)]);
    final ready = [
      for (final order in orders)
        if (LabelContent.of(order) case final label?) (id: '${order['id']}', label: label),
    ];
    if (ready.isEmpty) {
      Toasts.error('No label to print', description: 'An order has a pickup code only while it is ready to collect.');
      return;
    }
    if (!await run(settings, ready)) return;
    await api.markLabelsPrinted([for (final entry in ready) entry.id]);
    container.invalidate(openVendorOrdersProvider);
    for (final entry in ready) {
      container.invalidate(vendorOrderProvider(entry.id));
    }
    Toasts.success(done([for (final entry in ready) entry.label.ref]), description: 'Stick it on the package.');
  } on PlatformException catch (error) {
    _failed(error);
  } on MissingPluginException {
    Toasts.error("This phone can't print");
  } catch (error) {
    toastApiError(error);
  } finally {
    _busy = false;
  }
}

/// After "Mark ready", when this phone prints the labels.
Future<void> printLabelAfterReady(ProviderContainer container, String orderId) async {
  if (!container.read(labelAfterReadyProvider)) return;
  final settings = await container.read(labelSettingsProvider.future).catchError((_) => const LabelSettings());
  if (settings.enabled) await printLabels(container, [orderId]);
}
