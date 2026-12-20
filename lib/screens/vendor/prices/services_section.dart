import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../logic/vendor_format.dart';
import '../../secure/legal_service_row.dart';

/// Whether a service is on. Documents count as on until a shop turns them off, as on the shop page.
bool isServiceOn(List<Json>? settings, String service) {
  final row = settings?.where((entry) => entry['service_type'] == service).firstOrNull;
  return row != null ? toBool(row['is_enabled']) : service == 'NORMAL_PRINT';
}

/// The shop's service switches (expoPrintbotApp components/prices/ServicesSection.tsx `useServiceSwitch`): whether each
/// is on (the change shows at once while it saves) and a toggle that saves only that service, with a toast; a refused
/// change rolls back and shows the API's message.
class ServiceSwitch extends ChangeNotifier {
  ServiceSwitch(this._container);
  final ProviderContainer _container;
  final _optimistic = <String, bool>{};
  bool pending = false;

  bool isOn(List<Json>? settings, String service) => _optimistic[service] ?? isServiceOn(settings, service);

  Future<void> toggle(String service, bool next) async {
    final label = serviceInfo(service).label;
    _optimistic[service] = next;
    pending = true;
    notifyListeners();
    try {
      await _container.read(vendorApiProvider).updateServices([
        {'service_type': service, 'is_enabled': next},
      ]);
      Toasts.success(
        next ? '$label is on' : '$label is off',
        description: next ? 'Customers can order it from your shop page.' : "It's hidden from your shop page. Your prices stay saved.",
      );
      // Keep the new value on the switch until the list has reloaded, so it doesn't flick back.
      await _container.refresh(myServicesProvider.future).then<void>((_) {}, onError: (_) {});
      _container.invalidate(shopHasPricesProvider);
    } catch (error) {
      Toasts.error("Couldn't change $label", description: asApiError(error).message);
    } finally {
      _optimistic.remove(service);
      pending = false;
      if (hasListeners) notifyListeners();
    }
  }
}

/// Prices and services → "Services": one switch per service. A switch saves at once; a service that's off is hidden
/// from the shop page and keeps its prices. Legal documents keep their own row (it needs a secure device first).
class ServicesSection extends ConsumerStatefulWidget {
  const ServicesSection({super.key, required this.showLegal});
  final bool showLegal;

  @override
  ConsumerState<ServicesSection> createState() => _ServicesSectionState();
}

class _ServicesSectionState extends ConsumerState<ServicesSection> {
  // Made in initState: a first use in dispose would look up the ProviderScope from a deactivated element.
  late final ServiceSwitch _switch;

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _switch = ServiceSwitch(ProviderScope.containerOf(context, listen: false))..addListener(_changed);
  }

  @override
  void dispose() {
    _switch.removeListener(_changed);
    _switch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(myServicesProvider);
    if (settings.hasError && !settings.hasValue && !settings.isLoading) {
      return PbBanner(
        inset: true,
        tone: BannerTone.danger,
        title: "Your services didn't load",
        text: asApiError(settings.error!).message,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(myServicesProvider),
      );
    }
    final loading = settings.isLoading && !settings.hasValue;
    return ListSection(
      header: 'Services',
      footer: 'Turn a service off to hide it from your shop page. Its prices stay saved.',
      children: [
        for (final service in serviceOrder)
          if (service == 'LEGAL_DOCUMENTS')
            widget.showLegal ? const LegalServiceRow() : null
          else
            () {
              final tile = serviceInfo(service);
              return ListRow(
                icon: tile.icon,
                iconTone: tile.tone,
                title: tile.label,
                subtitle: tile.blurb,
                trailing: PbSwitch(
                  semanticLabel: tile.label,
                  value: _switch.isOn(settings.value, service),
                  onChanged: loading || _switch.pending ? null : (next) => _switch.toggle(service, next),
                ),
              );
            }(),
      ],
    );
  }
}
