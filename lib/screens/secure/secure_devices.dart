import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_error.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'legal/api.dart';
import 'legal/devices.dart';
import 'widgets/device_gate.dart';
import 'widgets/device_setup_sheet.dart';

const _maxDevices = 5;

/// "24 Oct 2026" (expoPrintbotApp lib/format.ts `formatDate`), or null.
String? formatDateOf(String? raw) {
  final parsed = raw == null ? null : DateTime.tryParse(raw);
  return parsed == null ? null : DateFormat('d MMM y').format(parsed.toLocal());
}

int _time(String? iso) => (iso == null ? null : DateTime.tryParse(iso))?.millisecondsSinceEpoch ?? 0;

/// Account → Secure devices, customers and shops (expoPrintbotApp app/(private)/(more)/secure-devices.tsx): a cobalt
/// hero (how many devices, whether this phone is set up) → how it works, overlapping it → the devices that can open
/// legal documents, each with its key fingerprint, "This phone", when it was last used, and Remove. Set up this phone
/// from here too.
class SecureDevicesScreen extends ConsumerStatefulWidget {
  const SecureDevicesScreen({super.key});

  @override
  ConsumerState<SecureDevicesScreen> createState() => _SecureDevicesScreenState();
}

class _SecureDevicesScreenState extends ConsumerState<SecureDevicesScreen> {
  String? _removingId;

  Future<void> _askRemove(SecureDevice device, SecureDevice? thisDevice) async {
    final mine = device.id == thisDevice?.id;
    final ok = await confirmAction(
      context,
      title: mine ? 'Remove this phone?' : 'Remove ${device.label}?',
      message: mine
          ? "Its keys are deleted from this phone, so it can't open legal documents any more. Documents only this phone could open can't be recovered."
          : "It won't be able to open your legal documents any more. Documents only it could open can't be recovered.",
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _removingId = device.id);
    try {
      final accountId = ref.read(currentAccountIdProvider);
      if (accountId == null) throw StateError('Sign in again to remove this device.');
      await removeDevice(ref.read(sealedApiProvider), ref.read(legalKeystoreProvider), accountId, device.id);
      Haptics.success();
      Toasts.success(mine ? 'This phone was removed' : '${device.label} was removed');
    } catch (error) {
      // The Expo app's query client shows a failed mutation as an error toast (never for 401 or a cancelled request).
      final mapped = asApiError(error);
      if (mapped.code != 'HTTP_401' && mapped.code != 'ABORTED') Toasts.error(mapped.title, description: mapped.message);
    } finally {
      ref.invalidate(deviceOverviewProvider);
      if (mounted) setState(() => _removingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(deviceOverviewProvider);
    final data = overview.value;
    final devices = data?.devices ?? const <SecureDevice>[];
    final thisDevice = data?.thisDevice;
    // This phone first, then the most recently used.
    final sorted = [...devices]..sort((a, b) {
        if (a.id == thisDevice?.id) return -1;
        if (b.id == thisDevice?.id) return 1;
        return _time(b.lastUsedAt ?? b.createdAt).compareTo(_time(a.lastUsedAt ?? a.createdAt));
      });

    final hero = BrandHero(
      icon: LucideIcons.lock_keyhole,
      eyebrow: 'Legal documents',
      title: 'Secure devices',
      subtitle: 'The devices that can open your legal documents.',
      children: [
        if (data != null)
          BrandChipRow(children: [
            BrandChip(icon: thisDevice != null ? LucideIcons.shield_check : LucideIcons.smartphone_nfc, label: thisDevice != null ? 'This phone is set up' : "This phone isn't set up"),
            BrandChip(label: 'of $_maxDevices devices', value: devices.length, semanticLabel: '${devices.length} of $_maxDevices devices set up'),
          ]),
      ],
    );

    final Widget list;
    if (overview.isLoading && data == null) {
      list = const SkeletonRows(count: 3, withLeading: true);
    } else if (overview.hasError && data == null) {
      list = EmptyState(
        tone: TileTone.danger,
        title: "Couldn't load your devices.",
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(deviceOverviewProvider),
      );
    } else {
      list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (thisDevice == null)
          PbCard(
            child: CardColumn(children: [
              const PbText("This phone isn't set up", variant: TextVariant.headline),
              const PbText('Set it up to write, open and edit legal documents here. You\'ll need your PrintBot password.', variant: TextVariant.subhead, tone: TextTone.textSecondary),
              PbButton(
                label: devices.length >= _maxDevices ? 'Remove a device to set up this phone' : 'Set up this phone',
                icon: LucideIcons.shield_check,
                fullWidth: true,
                onPressed: devices.length >= _maxDevices ? null : () => showDeviceSetupSheet(context),
              ),
            ]),
          ),
        if (sorted.isNotEmpty)
          ListSection(
            header: 'Your devices (${devices.length} of $_maxDevices)',
            footer:
                "You get a notification whenever a device is added. If you don't recognise one, remove it and change your password. Compare a device's key with the one shown on that device to be sure it's yours.",
            children: [
              for (var i = 0; i < sorted.length; i++)
                StaggeredIn(
                  index: i,
                  child: _DeviceRow(
                    device: sorted[i],
                    isThisDevice: sorted[i].id == thisDevice?.id,
                    removing: _removingId == sorted[i].id,
                    separator: i < sorted.length - 1,
                    onRemove: () => _askRemove(sorted[i], thisDevice),
                  ),
                ),
            ],
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: PbText('No devices are set up yet. You can set up up to $_maxDevices.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ),
      ], 24));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Secure devices',
      onRefresh: () => ref.refresh(deviceOverviewProvider.future),
      brandHeader: hero,
      children: [
        PbCard(
          child: CardColumn(children: [
            Semantics(header: true, child: const PbText('How it keeps them private', variant: TextVariant.headline)),
            const SecureDeviceFacts(),
          ]),
        ),
        SmoothSwitcher(child: KeyedSubtree(key: ValueKey(overview.isLoading && data == null ? 'loading' : (data == null ? 'error' : 'list')), child: list)),
      ],
    );
  }
}

/// One device: name, "This phone", key fingerprint (mono), last used / added, Remove.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device, required this.isThisDevice, required this.removing, required this.onRemove, this.separator = false});
  final SecureDevice device;
  final bool isThisDevice, removing, separator;
  final VoidCallback onRemove;

  static final _phoneLike = RegExp('iphone|ipad|android|pixel|galaxy|phone|oneplus|redmi|vivo|oppo|realme|moto', caseSensitive: false);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final lastUsedAt = device.lastUsedAt == null ? null : DateTime.tryParse(device.lastUsedAt!);
    final lastUsed = lastUsedAt != null ? 'Last used ${relativeTime(lastUsedAt.toLocal()).replaceFirst(RegExp(r'^Just now$'), 'just now')}' : 'Not used yet';
    final added = formatDateOf(device.createdAt);
    return ColoredBox(
      color: p.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          container: true,
          label: '${device.label}${isThisDevice ? ', this phone' : ''}. Key ${device.fingerprint}. $lastUsed.${added != null ? ' Added $added.' : ''}',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IconTile(_phoneLike.hasMatch(device.label) ? LucideIcons.smartphone : LucideIcons.laptop, tone: isThisDevice ? TileTone.legal : TileTone.neutral, size: 36, iconSize: 18),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    PbText(device.label, variant: TextVariant.bodyStrong, maxLines: 1),
                    if (isThisDevice) const Pill(label: 'This phone', tone: StatusTone.success, dot: false),
                  ]),
                  const SizedBox(height: 2),
                  SelectableText(device.fingerprint, style: PbText.styleOf(context, TextVariant.mono, color: p.textSecondary)),
                  const SizedBox(height: 2),
                  PbText([lastUsed, if (added != null) 'Added $added'].join(' · '), variant: TextVariant.footnote, tone: TextTone.textTertiary),
                ]),
              ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Align(
            alignment: Alignment.centerRight,
            child: PbButton(label: 'Remove', variant: ButtonVariant.destructiveSecondary, size: ButtonSize.sm, loading: removing, semanticLabel: 'Remove ${device.label}', onPressed: onRemove),
          ),
        ),
        if (separator) Container(height: 0.6, margin: const EdgeInsets.only(left: 64), color: p.border),
      ]),
    );
  }
}
