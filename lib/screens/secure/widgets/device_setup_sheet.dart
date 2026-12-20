import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/api_error.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../../vendor/data/vendor_api.dart' as vendor;
import '../legal/api.dart';
import '../legal/devices.dart';

/// The three things to know before setting up a device, in plain words. Also used on Secure devices.
const secureDeviceFacts = <({IconData icon, String text})>[
  (
    icon: LucideIcons.lock_keyhole,
    text: "Legal documents are locked with keys that stay on your devices. PrintBot can't open them, and neither can anyone else.",
  ),
  (
    icon: LucideIcons.smartphone,
    text:
        'A document opens only on devices that were set up when it was saved, or that another of your devices shared it with later (it does this by itself when you open it there).',
  ),
  (
    icon: LucideIcons.triangle_exclamation_point,
    text: "If you lose or reset a device, its keys are gone for good. Documents only it could open can't be recovered, by you or by us.",
  ),
];

class SecureDeviceFacts extends StatelessWidget {
  const SecureDeviceFacts({super.key});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < secureDeviceFacts.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(secureDeviceFacts[i].icon, tone: TileTone.legal, size: 32, iconSize: 16),
            const SizedBox(width: 12),
            Expanded(child: PbText(secureDeviceFacts[i].text, variant: TextVariant.subhead, tone: TextTone.textSecondary)),
          ]),
        ],
      ]);
}

class _SetupForm extends ChangeNotifier {
  _SetupForm() : label = TextEditingController(text: defaultDeviceLabel());
  final TextEditingController label;
  final password = TextEditingController();
  String? passwordError;
  ({String text, bool tooMany})? error;
  bool pending = false;
  int shake = 0;

  bool _disposed = false;

  void update(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    label.dispose();
    password.dispose();
    super.dispose();
  }
}

/// Sets up this phone for secure documents (expoPrintbotApp components/legal-docs/DeviceSetupSheet.tsx): a short
/// explanation, a name for the device and the account password (the only time the password is sent for this).
/// Handles a wrong password and the five-device limit. [onDone] runs after the device is set up (e.g. to retry what
/// needed it); [reason] says why it's needed right now.
Future<void> showDeviceSetupSheet(BuildContext context, {void Function(SecureDevice device)? onDone, String? reason}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final form = _SetupForm();
  final router = GoRouter.maybeOf(context);

  Future<void> submit(BuildContext sheetContext) async {
    if (form.pending) return;
    if (form.password.text.isEmpty) {
      form.update(() {
        form.passwordError = 'Enter your PrintBot password.';
        form.shake++;
      });
      return;
    }
    form.update(() {
      form.passwordError = null;
      form.error = null;
      form.pending = true;
    });
    try {
      final session = container.read(currentAccountIdProvider);
      if (session == null) throw StateError('Sign in again to set up this device.');
      final device = await setUpThisDevice(container.read(sealedApiProvider), container.read(legalKeystoreProvider), session, password: form.password.text, label: form.label.text);
      container.invalidate(deviceOverviewProvider);
      // A shop's first device makes Legal documents visible to customers.
      container.invalidate(vendor.myServicesProvider);
      if (!form._disposed) form.password.clear();
      Haptics.success();
      Toasts.success('This phone is set up', description: 'It can now open and save legal documents.');
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
      onDone?.call(device);
    } catch (cause) {
      Haptics.error();
      final mapped = asApiError(cause);
      form.update(() {
        if (mapped.reason == 'WRONG_PASSWORD') {
          form.passwordError = "That password isn't right. Try again.";
          form.shake++;
        } else if (mapped.reason == 'TOO_MANY_DEVICES') {
          form.error = (text: 'You already have 5 devices set up. Remove one you no longer use, then set up this phone.', tooMany: true);
        } else {
          form.error = (text: mapped.message, tooMany: false);
        }
      });
    } finally {
      form.update(() => form.pending = false);
    }
  }

  return showPbSheet<void>(
    context,
    title: 'Set up this phone',
    builder: (sheetContext) => ListenableBuilder(
      listenable: form,
      builder: (sheetContext, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          if (reason != null && reason.isNotEmpty) PbBanner(tone: BannerTone.info, text: reason),
          const PbText(
            "To write, open or edit legal documents on this phone, it needs its own keys. Your password confirms it's you; you'll get a notification that a device was added.",
            variant: TextVariant.callout,
            tone: TextTone.textSecondary,
          ),
          const SecureDeviceFacts(),
          if (form.error != null)
            PbBanner(
              tone: BannerTone.danger,
              text: form.error!.text,
              actionLabel: form.error!.tooMany ? 'Manage devices' : null,
              onAction: form.error!.tooMany
                  ? () {
                      Navigator.of(sheetContext).pop();
                      router?.push('/secure-devices');
                    }
                  : null,
            ),
          PbTextField(
            label: 'Device name',
            icon: LucideIcons.smartphone,
            controller: form.label,
            maxLength: 80,
            hint: 'Shown in your list of secure devices.',
            textCapitalization: TextCapitalization.words,
          ),
          Shake(
            trigger: form.shake == 0 ? null : form.shake,
            child: PbTextField(
              label: 'PrintBot password',
              icon: LucideIcons.key_round,
              controller: form.password,
              password: true,
              error: form.passwordError,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (form.passwordError != null) form.update(() => form.passwordError = null);
              },
              onSubmitted: (_) => submit(sheetContext),
            ),
          ),
        ], 16)),
      ),
    ),
    footer: (sheetContext) => ListenableBuilder(
      listenable: form,
      builder: (sheetContext, _) => PbButton(
        size: ButtonSize.lg,
        label: 'Set up this phone',
        icon: LucideIcons.shield_check,
        loading: form.pending,
        fullWidth: true,
        onPressed: () => submit(sheetContext),
      ),
    ),
  ).whenComplete(() => Future<void>.delayed(const Duration(milliseconds: 400), form.dispose));
}
