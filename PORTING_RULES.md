# Porting rules: Expo screens to Flutter, 1:1

> The port is finished and the Expo app was removed on 20 December 2026 (archived in
> `~/printbot-archive/expoPrintbotApp-2026-12-20.tar.gz`; extract it to `../expoPrintbotApp` to compare). Kept for
> how the screens were built and the motion rules.

The Flutter app must look and behave like `../expoPrintbotApp` on Android: same layout, spacing, colours, type, copy,
states, validation, haptics and navigation, plus the transitions and success/error moments described below. The design
language is `../design/printbot-design-language.md` (v4 "Bold brand"). Read this file before porting a screen.

## How to port a screen

1. Read the Expo screen (`expoPrintbotApp/app/...tsx`) and every feature component it imports (`components/<area>/*`),
   hook (`lib/...`) and API call (`lib/assetHooksApis/...`). Port the whole behaviour, not just the look.
2. Translate it into the matching Flutter file (the stub under `lib/screens/...` names its Expo source). Keep the same
   structure: one Dart widget per RN component, same names in Dart case, same order of elements, same props.
3. Use the kit in `lib/ui/` (a file-by-file translation of `expoPrintbotApp/components/ui`; import `ui/ui.dart`). Never
   use raw Material widgets where the kit has one (no `ListTile`, `ElevatedButton`, `AlertDialog`, `SnackBar`,
   `Card`, Material `Badge`/`Chip`/`Switch`, `InkWell` ripples). If the kit lacks something RN's `components/ui` has, write
   it in your own folder the same way and say so in your report.
4. Copy every user-visible string exactly from the Expo code (sentence case, punctuation, "₹", "·", "—", curly quotes).
5. Reference: `lib/screens/public/login.dart`, `auth_scaffold.dart` and `welcome.dart` are finished examples checked
   against the Expo app on the emulator.

| RN (`components/ui`) | Flutter (`lib/ui`) |
| --- | --- |
| `Text variant color tabular` | `PbText(text, variant:, tone: TextTone.x, tabular:)` |
| `Screen` (scroll, padded, onRefresh, footer, brandHeader) | `PbScreen(title:, navBar:, children:, padded:, onRefresh:, footer:, brandHeader:)` |
| native header / `useBrandNavBar` + `BrandHero` | `PbScreen(navBar: NavBarStyle.canvas / .brand / .none)` + `BrandHero` |
| `BrandHeader`, `BrandChip`, `BrandChipRow`, `Wordmark`, `BrandMark` | same names |
| `Button` (variant, size, icon, loading) | `PbButton(variant: ButtonVariant.x, size: ButtonSize.x)` |
| `IconButton` | `PbIconButton(tone: IconButtonTone.x, badge:)` |
| `Card` / `Panel` | `PbCard` |
| `ListSection`, `ListRow`, `ListItem`, `ListHeader` | same names (rows draw their own separators) |
| `Banner` | `PbBanner(tone: BannerTone.x)` |
| `EmptyState`, `Skeleton`, `SkeletonRows`, `IconTile`, `Avatar` | same names (`TileTone` for tones) |
| `Badge` / `StatusBadge` | `Pill` / `StatusBadge` (`StatusTone`, `Audience`) |
| `Chip`, `ChipGroup`, `SegmentedControl`, `Stepper`, `Switch` | `PbChip`, `ChipGroup`, `SegmentedControl`, `PbStepper`, `PbSwitch` |
| `TextField`, `SearchField` | `PbTextField`, `SearchField` |
| `Sheet` | `showPbSheet(context, title:, builder:, action:, footer:)` |
| `BottomBar` | `BottomBar(children:, value:, hint:, note:)` (pass as `PbScreen.footer`) |
| `OptionRow`, `OptionGroup` | same names |
| `OrderRow`, `ShopCard`, `ServiceTile(Grid)`, `PickupTicket`, `OrderTimeline` | same names |
| `ProgressSteps`, `StepTracker`, `NavTitle` | same names |
| `useUiStore.pushToast({kind,title,description})` | `Toasts.success/error/info(title, description:)` |
| `haptics.tap/select/success/warning/error` | `Haptics.tap/select/success/warning/error` |
| `serviceTile(type)`, `orderStatusLabel/Tone` | `serviceInfo(type)`, `orderStatusLabel/Tone` |

## Data and state

- API: `ref.read(apiClientProvider)` (`get/post/put/patch/delete/upload/getBytes`, envelope already unwrapped,
  errors thrown as `ApiError` with `message`, `status`, `reason`) and `apiProvider` (`PrintBotApi`, customer calls).
  Endpoints: `../nestPrintbotBackend/docs/api-contract-v2.md` and the Expo `lib/assetHooksApis/*/api.ts`.
- Session: `sessionProvider` (`status`, `role`, `user` JSON, `firstName`), `sessionProvider.notifier.signOut()` etc.
- State: Riverpod (`Notifier`, `FutureProvider.autoDispose`, `.family`). TanStack Query `refetchInterval` becomes a
  `Timer.periodic` that invalidates the provider while the screen is open.
- Formatting: `lib/core/format.dart` (`formatMoney`, `orderRef`, `formatDateTime`, `relativeTime`, `clockTime`,
  `greeting`, `pluralize`). Add what's missing from Expo's `lib/format.ts` in your own folder.
- Navigation paths are in `lib/core/router.dart` (`context.push('/checkout/review')`, `context.go('/home')`). Order
  detail opens inside the current tab: `/home/orders/:id` from Shops, `/orders/:id` from Orders.

## Motion and feedback (on top of 1:1)

Spec §3.6: 150–200 ms ease-out, press scale 0.98, sheets 250 ms, no bounce, no confetti, honour Reduce Motion
(`Motion.reduced(context)`; the kit already does). Use:

- Pressables: the kit's buttons, rows and cards already scale or tint on press. Keep RN's haptics on every action.
- Loading → content: `SkeletonRows`/`Skeleton` while loading (never a spinner for lists), then `SmoothSwitcher`.
- Lists: wrap rows/cards in `StaggeredIn(index:)` on first appearance.
- Errors: `PbBanner(tone: danger)` fades in; wrap a refused form or a wrong code in `Shake(trigger:)`; `Toasts.error`.
- Success: `Toasts.success` where RN pushes a success toast; `SuccessCheck` for big moments (order sent, code
  verified, payment done, account created).
- Values that change (totals, counts, statuses): `AnimatedSwitcher` cross-fades.

## Boundaries

- Edit only the files you were given and new files under your own folder. Do not edit `lib/ui/*`, `lib/core/*`,
  `lib/data/*`, `lib/screens/shell.dart`, `lib/main.dart`, `pubspec.yaml`, or another area's files. If you need a
  shared change, work around it in your folder and list the change you'd make in your report.
- No new packages, no downloads, no network calls to anything (write code only), no git commits, no builds on the
  emulator (`adb`, `flutter build/run`), no backend changes.
- Check your work: `dart analyze lib/screens/<your folder>` clean; unit tests for pure logic you port in
  `test/<area>_test.dart`, run with `flutter test test/<area>_test.dart`.
- Flutter SDK: `export PATH=$HOME/development/flutter/bin:$PATH`.
