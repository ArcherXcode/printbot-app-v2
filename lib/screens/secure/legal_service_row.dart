import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../ui/ui.dart';
import '../vendor/data/vendor_api.dart' show myServicesProvider, vendorApiProvider;
import 'legal/devices.dart';
import 'widgets/device_setup_sheet.dart';

/// Shop Account → Legal documents (expoPrintbotApp components/legal-docs/LegalServiceRow.tsx): opts the shop in to
/// end-to-end encrypted legal documents. Switching it on needs at least one secure device (`SECURE_DEVICE_REQUIRED`):
/// then this phone is offered for setup, and it retries. Put it in a ListSection like any row.
class LegalServiceRow extends ConsumerStatefulWidget {
  const LegalServiceRow({super.key, this.separator});
  final bool? separator;

  @override
  ConsumerState<LegalServiceRow> createState() => _LegalServiceRowState();
}

class _LegalServiceRowState extends ConsumerState<LegalServiceRow> {
  bool? _optimistic;
  bool _pending = false;

  Future<void> _toggle(bool next) async {
    setState(() {
      _optimistic = next;
      _pending = true;
    });
    try {
      await ref.read(vendorApiProvider).updateServices([
        {'service_type': 'LEGAL_DOCUMENTS', 'is_enabled': next},
      ]);
      ref.invalidate(myServicesProvider);
      Haptics.success();
      Toasts.success(
        next ? 'Legal documents is on' : 'Legal documents is off',
        description: next ? 'Customers can now send you end-to-end encrypted legal documents.' : "Customers can't order legal documents from you now.",
      );
    } catch (error) {
      final mapped = asApiError(error);
      if (mapped.reason == 'SECURE_DEVICE_REQUIRED') {
        if (mounted) {
          showDeviceSetupSheet(
            context,
            reason: 'Legal documents are encrypted for your devices only, so set up this phone before switching the service on.',
            onDone: (_) {
              if (mounted) _toggle(true);
            },
          );
        }
      } else {
        Haptics.error();
        Toasts.error("Couldn't change Legal documents", description: mapped.message);
      }
    } finally {
      if (mounted) {
        setState(() {
          _optimistic = null;
          _pending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(myServicesProvider);
    final overview = ref.watch(deviceOverviewProvider).value;
    final row = (settings.value ?? const <Json>[]).where((s) => s['service_type'] == 'LEGAL_DOCUMENTS').firstOrNull;
    final saved = row != null && (asBool(row['is_enabled']) ?? false);
    final enabled = _optimistic ?? saved;
    final noDevices = overview != null && overview.devices.isEmpty;
    final loading = settings.isLoading && !settings.hasValue;
    final subtitle = enabled
        ? (noDevices ? 'Hidden from customers until one of your devices is set up for secure documents.' : 'Customers can send you end-to-end encrypted agreements and affidavits.')
        : 'Agreements and affidavits, end-to-end encrypted. Needs a secure device.';
    return ListRow(
      icon: LucideIcons.file_lock,
      iconTone: TileTone.legal,
      title: 'Legal documents',
      subtitle: loading ? null : subtitle,
      separator: widget.separator,
      trailing: PbSwitch(semanticLabel: 'Legal documents', value: enabled, onChanged: loading || _pending ? null : _toggle),
    );
  }
}
