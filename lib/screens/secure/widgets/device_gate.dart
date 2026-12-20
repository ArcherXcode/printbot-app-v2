import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../legal/api.dart';
import '../legal/devices.dart';
import 'device_setup_sheet.dart';

/// Children of a padded card, 12 pt apart (RN `Card`'s gap).
class CardColumn extends StatelessWidget {
  const CardColumn({super.key, required this.children});
  final List<Widget?> children;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: spaced(children, 12));
}

/// Shows [builder]'s content only once this phone is set up for secure documents (expoPrintbotApp
/// components/legal-docs/DeviceGate.tsx); otherwise an inline card that explains why and opens the setup sheet.
class DeviceGate extends ConsumerWidget {
  const DeviceGate({super.key, required this.message, this.title = 'Set up this phone first', this.builder});

  /// What setting up lets the person do here.
  final String message;
  final String title;

  /// The content once this device is set up (null: nothing, as `{null}` in the Expo screens).
  final List<Widget> Function(SecureDevice device)? builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(deviceOverviewProvider);
    final data = overview.value;
    if (overview.isLoading && data == null) return const SkeletonRows(count: 2, withLeading: true);
    if (overview.hasError && data == null) {
      return PbBanner(
        inset: true,
        tone: BannerTone.danger,
        text: "Couldn't check this phone's secure-document keys. Check your connection and try again.",
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(deviceOverviewProvider),
      );
    }
    final device = data?.thisDevice;
    if (device != null) {
      final children = builder?.call(device) ?? const <Widget>[];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, 24));
    }

    return PbCard(
      child: CardColumn(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const IconTile(LucideIcons.shield_check, tone: TileTone.legal, size: 44, iconSize: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: PbText(title, variant: TextVariant.headline)),
              const SizedBox(height: 4),
              PbText(message, variant: TextVariant.subhead, tone: TextTone.textSecondary),
            ]),
          ),
        ]),
        PbButton(label: 'Set up this phone', icon: LucideIcons.shield_check, fullWidth: true, onPressed: () => showDeviceSetupSheet(context)),
      ]),
    );
  }
}
