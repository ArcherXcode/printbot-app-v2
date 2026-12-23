import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/biometrics.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/offline/network_status.dart';
import '../../core/push/push.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/google_sign_in.dart' show googleOffered;
import '../../features/auth/google_widgets.dart';
import '../../features/auth/methods_api.dart';
import '../../features/discovery/location.dart';
import '../../features/discovery/places.dart' show Coords;
import '../../features/offline/offline.dart';
import '../../features/orders/common.dart';
import '../../features/orders/notifications_bell.dart';
import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../features/device/contact.dart';
import '../../ui/ui.dart';
import 'account/account_data.dart';
import 'account/account_sheets.dart';
import 'account/notifications_row.dart';
import 'account/sign_in_security.dart';
import '../secure/legal/devices.dart' show SecureDeviceStatus, secureDeviceProvider;
import '../secure/legal_service_row.dart';
import '../vendor/data/vendor_api.dart' show myOffersProvider;
import 'account/theme_mode.dart';
import 'discovery/location_picker_sheet.dart';
import 'orders/order_format.dart';
import 'support/tickets.dart';

/// The app's version from pubspec.yaml (Flutter passes it to Dart at build time).

/// Account (expoPrintbotApp components/account/AccountScreen.tsx, §6 v4): a brand header like the Shops tab's → the
/// profile card (initials on brand, name, email) overlapping it → grouped settings with icon tiles tinted by group →
/// sign out. Used by the customer and shop Account tabs and, [pushed] under a cobalt nav bar, by the admin
/// "More → Account" screen (the default for admins).
///
/// Sign-in and security (docs/sign-in-methods.md): the password, passkeys, two-step verification with its recovery
/// codes, a linked Google account, biometric unlock, secure devices and signing out everywhere. Shop accounts handle
/// payouts, so for them it comes first, with a nudge until they have a passkey or two-step verification (owner decision
/// 5). A server without these routes shows only the rows it had before.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key, this.pushed});
  final bool? pushed;

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  bool _updatingShop = false;

  /// Null when this phone has no biometrics set up (the row is hidden, as in the Expo app).
  BiometricKind? _biometrics;
  bool _switchingBiometrics = false;

  @override
  void initState() {
    super.initState();
    _loadBiometrics();
  }

  Future<void> _loadBiometrics() async {
    final controller = ref.read(biometricsProvider.notifier);
    final kind = await controller.isAvailable() ? await controller.kind() : null;
    if (mounted) setState(() => _biometrics = kind);
  }

  /// On: asks for the fingerprint or face first. Off: asks once, then PrintBot opens without it.
  Future<void> _toggleBiometrics(bool next) async {
    final name = _biometrics?.name ?? 'biometrics';
    final controller = ref.read(biometricsProvider.notifier);
    if (next) {
      final session = ref.read(sessionProvider);
      setState(() => _switchingBiometrics = true);
      try {
        if (await controller.setEnabled(true, account: session.userId, name: session.firstName)) Haptics.success();
      } finally {
        if (mounted) setState(() => _switchingBiometrics = false);
      }
      return;
    }
    final ok = await confirmAction(context, title: 'Turn off biometric unlock?', message: 'PrintBot will open without asking for $name.', confirmLabel: 'Turn off');
    if (ok) await controller.setEnabled(false, account: null);
  }

  Future<void> _signOut() async {
    final ok = await confirmAction(context, title: 'Sign out?', message: 'You can sign back in any time.', confirmLabel: 'Sign out', destructive: true);
    if (!ok) return;
    Haptics.tap();
    // Needs the session, so before it ends: stop push to this phone.
    await ref.read(pushControllerProvider).unregisterPushNotifications();
    // Signed out: the router shows sign-in.
    await ref.read(sessionProvider.notifier).signOut();
  }

  Future<void> _signOutEverywhere() async {
    final ok = await confirmAction(
      context,
      title: 'Sign out of all devices?',
      message: "You'll need to sign in again on every phone and browser.",
      confirmLabel: 'Sign out everywhere',
      destructive: true,
    );
    if (!ok) return;
    try {
      await logoutAll(ref.read(apiClientProvider));
      // The access token still works until it runs out.
      await ref.read(pushControllerProvider).unregisterPushNotifications();
      await endLocalSession(ref);
    } catch (error) {
      Haptics.error();
      Toasts.error("Couldn't sign out your devices", description: '${asApiError(error).message} Nothing changed, so please try again.');
    }
  }

  /// The API only deletes customers' accounts; a shop's is closed by PrintBot.
  Future<void> _closeShop() async {
    final ok = await confirmAction(
      context,
      title: "Close your shop's account?",
      message: "Email $supportEmail from your account's email address and ask us to close it. Open orders and payouts are settled first.",
      confirmLabel: 'Write email',
    );
    if (!ok) return;
    if (!await sendEmail(supportEmail) && mounted) notify(context, 'No email app found', "Write to $supportEmail from your account's email address.");
  }

  /// Optimistic, like Expo's cache update: the signed-in shop's profile flips right away and rolls back on error.
  Future<void> _toggleShopOpen(bool next, Json vendor) async {
    if (refuseOffline(ref.read(networkStatusProvider), next ? 'Opening the shop' : 'Closing the shop')) return;
    final opensAt = shopOpensAt(vendor);
    final session = ref.read(sessionProvider.notifier);
    session.patchVendor({'is_open': next});
    setState(() => _updatingShop = true);
    try {
      await updateMyVendorBusiness(ref.read(apiClientProvider), {'is_open': next});
      await ref.refresh(meProvider.future).catchError((_) => <String, dynamic>{});
      Toasts.success(
        next ? 'Shop is open' : 'Shop is closed',
        description: !next ? 'New orders are paused.' : (opensAt != null ? 'Customers can order from $opensAt.' : 'Customers can order now.'),
      );
    } catch (error) {
      session.patchVendor({'is_open': !next});
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _updatingShop = false);
    }
  }

  /// Account → Location: the device location (asks for the permission; then shops are measured from the phone again)
  /// or a picked place, which also joins the recent places.
  void _locationSheet(String? currentLabel) => showLocationPickerSheet(
        context,
        currentLabel: currentLabel,
        onUseMyLocation: () async {
          final permission = await ref.read(deviceLocationSourceProvider).request().catchError((_) => DevicePermission.denied);
          if (permission == DevicePermission.granted) ref.read(discoveryStoreProvider.notifier).setManualLocation(null);
        },
        onPick: (label, Coords coords, {area, city, state}) {
          final location = ManualLocation(label: label, lat: coords.lat, lng: coords.lng, area: area, city: city, state: state);
          ref.read(discoveryStoreProvider.notifier)
            ..setManualLocation(location)
            ..addRecentPlace(location);
          Haptics.success();
        },
      );

  void _appearanceSheet() => showPbSheet<void>(
        context,
        title: 'Appearance',
        cancelLabel: 'Close',
        action: (sheetContext) => SheetAction(label: 'Done', onPressed: () => Navigator.of(sheetContext).pop()),
        builder: (_) => Consumer(
          builder: (context, ref, _) {
            final mode = ref.watch(appearanceProvider);
            return ListSection(footer: "System follows your phone's light or dark setting.", children: [
              for (final option in AppearanceMode.values)
                ListRow(title: option.label, selected: mode == option, onPressed: () => ref.read(appearanceProvider.notifier).set(option)),
            ]);
          },
        ),
      );

  /// Sign-in and security: one widget (the shop owners' nudge and the section), placed first for shops.
  Widget _signInSecurity({
    required bool isVendor,
    required bool isAdmin,
    required bool twoFactorOn,
    required bool biometricsEnabled,
    required SecureDeviceStatus? secure,
    required bool secureKnown,
  }) {
    final methods = ref.watch(signInMethodsProvider).value;
    final passkeys = methods?.passkeys ?? const <Passkey>[];
    final authenticator = methods?.twoFactorMethod == 'authenticator';
    final recovery = methods?.recoveryCodes;
    // Google is for customers and shops (the admin sign-in has none), on a phone that can get its tokens.
    final config = ref.watch(signInMethodsConfigProvider).value ?? SignInMethodsConfig.off;
    final google = methods != null && methods.googleAvailable && !isAdmin && googleOffered(ref, config);
    final passkeysOffered = methods?.passkeysAvailable ?? false;
    final unprotected = isVendor && methods != null && !twoFactorOn && passkeys.isEmpty;
    final section = ListSection(
      header: 'Sign-in and security',
      headerIcon: LucideIcons.shield_check,
      footer: isVendor ? "Your shop's payouts depend on this account. Keep it locked down." : null,
      children: [
        ListRow(icon: LucideIcons.key_round, iconTone: TileTone.success, title: 'Change password', onPressed: () => showPasswordSheet(context, ref)),
        if (passkeysOffered)
          ListRow(
            icon: LucideIcons.fingerprint_pattern,
            iconTone: TileTone.success,
            title: 'Passkeys',
            subtitle: passkeys.isNotEmpty ? 'Sign in without a password' : 'Sign in with your fingerprint, face or screen lock.',
            value: passkeys.isNotEmpty ? '${passkeys.length}' : 'Not set up',
            onPressed: () => showPasskeysSheet(context),
          ),
        ListRow(
          icon: LucideIcons.shield_check,
          iconTone: TileTone.success,
          title: 'Two-step verification',
          subtitle: !twoFactorOn ? null : (authenticator ? 'Authenticator app' : 'Email codes'),
          value: twoFactorOn ? 'On' : 'Off',
          onPressed: () => showTwoFactorSheet(context, enabled: twoFactorOn, onChanged: () => reloadProfile(ref)),
        ),
        if (authenticator && recovery != null && recovery.available)
          ListRow(
            icon: LucideIcons.life_buoy,
            iconTone: recovery.low ? TileTone.warning : TileTone.success,
            title: 'Recovery codes',
            subtitle: recovery.total == 0 ? 'Not made yet. Make them in case you lose your phone.' : "For when you can't use your authenticator app.",
            value: recovery.total == 0 ? null : '${recovery.remaining} of ${recovery.total} left',
            onPressed: () => showRecoveryCodesSheet(context),
          ),
        if (google)
          ListRow(
            leading: const GoogleTile(size: 36),
            leadingWidth: 36,
            title: 'Google account',
            subtitle: methods.google.linked ? 'Sign in with Google' : null,
            value: methods.google.linked ? 'Linked' : 'Not linked',
            onPressed: () => showGoogleAccountSheet(context),
          ),
        if (_biometrics case final biometrics?)
          ListRow(
            icon: biometrics.face ? LucideIcons.scan_face : LucideIcons.fingerprint_pattern,
            iconTone: TileTone.success,
            title: 'Unlock with ${biometrics.name}',
            trailing: PbSwitch(
              semanticLabel: 'Unlock with ${biometrics.name}',
              value: biometricsEnabled,
              onChanged: _switchingBiometrics ? null : _toggleBiometrics,
            ),
          ),
        if (!isAdmin)
          ListRow(
            icon: LucideIcons.lock_keyhole,
            iconTone: TileTone.success,
            title: 'Secure devices',
            subtitle: secureKnown ? (secure!.isSetUp ? 'This phone can open legal documents.' : "For legal documents. This phone isn't set up.") : 'For legal documents.',
            value: secureKnown && secure!.deviceCount > 0 ? '${secure.deviceCount}' : null,
            onPressed: () => context.push('/secure-devices'),
          ),
        ListRow(icon: LucideIcons.monitor_smartphone, iconTone: TileTone.success, title: 'Sign out of all devices', onPressed: _signOutEverywhere),
      ],
    );
    if (!unprotected) return section;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: context.gutter,
        child: PbBanner(
          tone: BannerTone.warning,
          icon: LucideIcons.shield_ellipsis,
          title: 'Protect your shop account',
          text: "Add a passkey or turn on an authenticator app, so a stolen password alone can't get in.",
          actionLabel: passkeysOffered ? 'Add a passkey' : 'Turn on two-step verification',
          onAction: passkeysOffered ? () => showPasskeysSheet(context) : () => showTwoFactorSheet(context, enabled: false, onChanged: () => reloadProfile(ref)),
        ),
      ),
      const SizedBox(height: 16),
      section,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final role = session.role;
    final isVendor = role == Role.vendor;
    final isCustomer = role == Role.user || role == null;
    final pushed = widget.pushed ?? role == Role.admin;
    final meQuery = ref.watch(meProvider);
    final sessionUser = session.user;
    final profile = meQuery.value ?? sessionUser;
    final vendor = profile['vendor'] is Map ? asJson(profile['vendor']) : null;
    final givenName = asString(profile['first_name']) ?? '';
    final lastName = asString(profile['last_name']) ?? '';
    final joined = '$givenName $lastName'.trim();
    final fullName = joined.isNotEmpty ? joined : (asString(sessionUser['username']) ?? 'Your account');
    final initials = '${givenName.isNotEmpty ? givenName[0] : ''}${lastName.isNotEmpty ? lastName[0] : ''}'.toUpperCase();
    final twoFactorOn = asBool(profile['is_2fa_enabled']) ?? asBool(profile['two_factor_enabled']) ?? false;
    // The signed-in shop's profile in the session flips as soon as the switch does (`patchVendor`).
    final shopOpen = asBool((session.vendor.isNotEmpty ? session.vendor : vendor)?['is_open']) ?? false;
    final payoutCycle = toPayoutCycle(vendor?['settlement_period']);
    final fees = isVendor ? ref.watch(feesProvider).value : null;
    final runningOffers = isVendor ? (ref.watch(myOffersProvider).value ?? const <Json>[]).where((offer) => offer['status'] == 'active').length : 0;
    final cycleCommission = fees?.cycle(payoutCycle)?.commissionPercent;
    // Secure devices (legal documents) are for customers and shops, not admins.
    final secure = role != Role.admin ? ref.watch(secureDeviceProvider) : null;
    final secureKnown = secure != null && !secure.loading && (secure.error == null || secure.isSetUp || secure.deviceCount > 0);
    final discovery = isCustomer ? ref.watch(discoveryStoreProvider) : null;
    final manualLocation = discovery?.manualLocation;
    final deviceAreaLabel = discovery?.deviceAreaLabel;
    final locationLabel = manualLocation != null ? manualLocation.label : (deviceAreaLabel != null ? 'Near $deviceAreaLabel' : 'Current location');
    final appearance = ref.watch(appearanceProvider);
    final biometricsEnabled = ref.watch(biometricsProvider).enabled;
    final contact = asString(profile['email']) ?? asString(sessionUser['email']) ?? asString(profile['phone']) ?? asString(sessionUser['phone']) ?? '';
    final headerLine = isVendor ? 'Your shop, payouts and security.' : (isCustomer ? 'Profile, preferences and security.' : 'Profile and security.');
    final vendorStatus = asString(vendor?['status']);
    final signInSecurity = _signInSecurity(
      isVendor: isVendor,
      isAdmin: role == Role.admin,
      twoFactorOn: twoFactorOn,
      biometricsEnabled: biometricsEnabled,
      secure: secure,
      secureKnown: secureKnown,
    );

    return PbScreen(
      navBar: pushed ? NavBarStyle.brand : NavBarStyle.none,
      title: 'Account',
      onRefresh: () async {
        await ref.refresh(meProvider.future).catchError((_) => <String, dynamic>{});
      },
      // The voltrack page header: "Account" and what is on it (the admin's, pushed from More, has the back arrow).
      header: pushed
          ? PageHeader(title: 'Your account', tags: const [Pill(label: 'PrintBot admin', tone: StatusTone.accent, dot: false, ring: true)], subtitle: headerLine)
          : PageHeader(title: 'Account', back: false, subtitle: headerLine, actions: const [NotificationsBell()]),
      children: [
        PbCard(
          padded: false,
          onPressed: () => showProfileSheet(
            context,
            ref,
            profile,
            closeAccountLabel: isCustomer ? 'Delete account' : (isVendor ? "Close your shop's account" : null),
            onCloseAccount: isCustomer ? () => showDeleteAccountSheet(context, ref) : (isVendor ? _closeShop : null),
          ),
          semanticLabel: '$fullName. Edit profile',
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Avatar(initials: initials.isEmpty ? 'P' : initials, size: 56, tone: AvatarTone.brand),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  AnimatedSwitcher(
                    duration: Motion.of(context, Motion.press),
                    layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                    child: PbText(fullName, key: ValueKey(fullName), variant: TextVariant.title3, maxLines: 2),
                  ),
                  const SizedBox(height: 2),
                  PbText(contact, variant: TextVariant.subhead, tone: TextTone.textSecondary, maxLines: 1),
                  const SizedBox(height: 6),
                  const PbText('Edit profile', variant: TextVariant.footnoteStrong, tone: TextTone.link),
                ]),
              ),
            ]),
          ),
        ),
        if (meQuery.isLoading && sessionUser.isEmpty) Padding(padding: context.gutter, child: const Skeleton(height: 44)),
        offlineNotice(ref, const [profileSlot], note: 'Changes to your account need the internet.'),

        // Shops: their payouts depend on this account, so its security comes first.
        if (isVendor) signInSecurity,

        if (isVendor && vendor != null)
          ListSection(header: 'Shop', headerIcon: LucideIcons.store, footer: 'Customers can’t order outside your opening hours. Turn off “Open for orders” for breaks.', children: [
            ListRow(
              icon: LucideIcons.power,
              iconTone: shopOpen ? TileTone.success : TileTone.neutral,
              title: 'Open for orders',
              trailing: PbSwitch(semanticLabel: 'Open for orders', value: shopOpen, onChanged: _updatingShop ? null : (next) => _toggleShopOpen(next, vendor)),
            ),
            ListRow(icon: LucideIcons.clock, iconTone: TileTone.brand, title: 'Hours', value: shopHoursLabel(vendor), onPressed: () => showShopDetailsSheet(context, ref, vendor)),
            ListRow(icon: LucideIcons.store, iconTone: TileTone.brand, title: 'Shop name', value: asString(vendor['business_legal_name'])),
            ListRow(icon: LucideIcons.tags, iconTone: TileTone.brand, title: 'Prices and services', subtitle: 'What you print and what it costs', onPressed: () => context.push('/prices')),
            ListRow(
              icon: LucideIcons.ticket_percent,
              iconTone: TileTone.success,
              title: 'Offers',
              subtitle: 'Discounts for your customers',
              value: runningOffers > 0 ? '$runningOffers running' : null,
              onPressed: () => context.push('/offers'),
            ),
            if (vendorStatus == 'approved') const LegalServiceRow(),
            ListRow(
              icon: LucideIcons.badge_check,
              iconTone: vendorStatus == 'approved' ? TileTone.success : (vendorStatus == 'pending' ? TileTone.warning : TileTone.danger),
              title: 'Status',
              value: switch (vendorStatus) {
                'approved' => 'Approved',
                'pending' => 'Waiting for approval',
                'suspended' => 'Suspended',
                _ => 'Not approved',
              },
            ),
          ]),

        if (isVendor && vendor != null)
          ListSection(
            header: 'Payouts and fees',
            headerIcon: LucideIcons.landmark,
            footer: "Prices include GST. Payment processing and PrintBot's commission come off each order; the rest is paid to your bank.",
            children: [
              ListRow(
                icon: LucideIcons.calendar_sync,
                iconTone: TileTone.success,
                title: 'Payout cycle',
                subtitle: cycleCommission != null ? '${formatPercent(cycleCommission)} commission + GST' : null,
                value: cycleLabel(payoutCycle),
                onPressed: () => showPayoutCycleSheet(
                  context,
                  current: payoutCycle,
                  save: (cycle) async {
                    await updateMyVendorBusiness(ref.read(apiClientProvider), {'settlement_period': cycle});
                    ref.invalidate(meProvider);
                  },
                ),
              ),
              ListRow(
                icon: LucideIcons.calculator,
                iconTone: TileTone.success,
                title: 'What you receive',
                subtitle: 'Fee breakdown and price calculator',
                onPressed: () => showFeeCalculatorSheet(context, cycle: payoutCycle),
              ),
            ],
          ),

        ListSection(header: 'Preferences', headerIcon: LucideIcons.sliders_horizontal, children: [
          if (isCustomer) ListRow(icon: LucideIcons.map_pin, iconTone: TileTone.brand, title: 'Location', value: locationLabel, onPressed: () => _locationSheet(manualLocation?.label ?? deviceAreaLabel)),
          const NotificationsRow(),
          ListRow(icon: LucideIcons.sun_moon, iconTone: TileTone.brand, title: 'Appearance', value: appearance.label, onPressed: _appearanceSheet),
        ]),

        if (!isVendor) signInSecurity,

        ListSection(header: 'Help and legal', headerIcon: LucideIcons.life_buoy, children: [
          if (isCustomer) ListRow(icon: LucideIcons.credit_card, iconTone: TileTone.warning, title: 'Payments and refunds', onPressed: () => context.push('/payments')),
          if (role != Role.admin) ListRow(icon: LucideIcons.life_buoy, iconTone: TileTone.warning, title: 'Help and support', onPressed: () => context.push('/support')),
          ListRow(icon: LucideIcons.file_text, iconTone: TileTone.neutral, title: 'Terms of service', onPressed: () => context.push('/legal/terms')),
          ListRow(icon: LucideIcons.receipt_text, iconTone: TileTone.neutral, title: 'Privacy policy', onPressed: () => context.push('/legal/privacy')),
          ListRow(icon: LucideIcons.undo_2, iconTone: TileTone.neutral, title: 'Refund policy', onPressed: () => context.push('/legal/refund')),
          ListRow(icon: LucideIcons.package, iconTone: TileTone.neutral, title: 'Pickup policy', onPressed: () => context.push('/legal/pickup')),
        ]),

        const ListSection(header: 'App', headerIcon: LucideIcons.smartphone, children: [
          ListRow(icon: LucideIcons.smartphone, iconTone: TileTone.neutral, title: 'App version', value: appVersion, chevron: false),
        ]),

        ListSection(children: [
          // Deleting the account (or closing the shop's) is at the bottom of Edit profile.
          ListRow(icon: LucideIcons.log_out, iconTone: TileTone.danger, title: 'Sign out', destructive: true, chevron: false, onPressed: _signOut),
        ]),
      ],
    );
  }
}
