# PrintBot (Flutter)

A Flutter rewrite of the PrintBot mobile app (`../expoPrintbotApp`), against the same API, built to match it screen
for screen: customers (find a shop, upload, choose options, pay, follow the order, legal documents), shops (order
board, pickup codes, earnings, prices and stationery, offers) and admins (overview, shops, orders, money, coupons,
fees, support, audit). It adds page transitions, success checks and a shake on refused forms; it also has biometric
unlock and "Share to PrintBot" from other apps. What is ported, what was checked on the emulator and what is next:
[PORTING.md](PORTING.md).

PrintBot's mobile app since 20 December 2026, when it replaced the Expo app (archived in `~/printbot-archive/`).
Debug builds install as "PrintBot (Flutter)" (`cloud.printbot.app.flutter`); release builds are `cloud.printbot.app`.

## Run

```bash
flutter pub get
flutter test
flutter analyze
```

Against the local stack (`~/.printbot-local/start-stack.sh`, API on :3100, Razorpay mock on :4010), on the Android
emulator:

```bash
adb reverse tcp:3100 tcp:3100 && adb reverse tcp:4010 tcp:4010
flutter run --dart-define=PRINTBOT_API_URL=http://127.0.0.1:3100 \
            --dart-define=PRINTBOT_RAZORPAY_CHECKOUT_JS=http://127.0.0.1:4010/checkout.js
```

Or build and install without the debugger:

```bash
flutter build apk --debug --target-platform android-x64 --dart-define=PRINTBOT_API_URL=http://127.0.0.1:3100 --dart-define=PRINTBOT_RAZORPAY_CHECKOUT_JS=http://127.0.0.1:4010/checkout.js
```

```bash
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

The mock checkout script is used only in debug builds; release builds always load Razorpay's. Demo accounts:
`../nestPrintbotBackend/docs/demo-accounts.md`.

## Settings (`--dart-define`)

| Name | Default | What |
| --- | --- | --- |
| `PRINTBOT_API_URL` | `https://api.printbot.cloud` | API origin (`/v1/api` is added) |
| `PRINTBOT_RAZORPAY_CHECKOUT_JS` | Razorpay's | Debug only: a local checkout stand-in |
| `PRINTBOT_CHECKOUT_PAGE_ORIGIN` | `http://localhost` (debug), `https://checkout.printbot.cloud` | Origin the checkout page runs under; never the API's |
| `PRINTBOT_WEBSITE_URL` | `https://printbot.cloud` | Links to the website |

## Layout

- `lib/core/`: config, theme (design tokens), API client, session and biometric unlock, router, share intake,
  formatting, `sealed/` (the end-to-end encryption library for legal documents) and `offline/` (the encrypted offline
  copy and the network state: [docs/offline.md](docs/offline.md))
- `lib/data/`: models and endpoints
- `lib/ui/`: the kit, a file-by-file translation of `expoPrintbotApp/components/ui` (text, buttons, fields, lists,
  cards, sheets, dialogs, page header, pickup ticket, timeline, toasts, motion); import `lib/ui/ui.dart`. Its layout
  language is the web app's voltrack language (reactPrintbotDashboard `docs/design-system.md` §0): the page header
  (`PageHeader`), section cards (`ListSection` with a header row), KPI tiles (`StatGrid`), 20 dp tags (`Pill`), the
  filled brand pill for the chosen tab and segment, a 12 dp gutter and gap; PrintBot's own palettes
- `lib/features/`: state and API calls shared by several screens (checkout, discovery, orders, auth, fees, legal)
- `lib/screens/`: one folder per role (`public`, `customer`, `vendor`, `admin`, `secure`, `legal`), one file per Expo
  route; `shell.dart` has the tab bars
- `test/`: unit and widget tests; `test/fixtures/sealed_vectors.json` and `tool/sealed_interop.ts` check the
  encryption against the TypeScript library (`bun --no-env-file tool/sealed_interop.ts`)
- `PORTING_RULES.md`: how a screen is ported (Expo → kit mapping, motion rules)

## Release build

Release builds are `cloud.printbot.app` and talk to `https://api.printbot.cloud` (the defaults in `lib/core/config.dart`;
no `--dart-define` needed). Two things live outside git:

- **Firebase** (push): `android/app/src/release/google-services.json` and `src/profile/` (app `cloud.printbot.app`),
  `android/app/src/debug/google-services.json` (app `cloud.printbot.app.flutter`), from the Firebase project
  `printbot-b2fc5` (Project settings → General). Without them the app runs, but without push.
- **The release key**: `PRINTBOT_SIGNING_PROPERTIES` points at its `key.properties` (`storeFile`, `storePassword`,
  `keyAlias`, `keyPassword`). Without it, release builds are signed with the debug key and Gradle warns: never publish
  those. Every update must be signed with the same key, or phones won't install it over the app they have.

```bash
PRINTBOT_SIGNING_PROPERTIES="$HOME/Documents/Printbot Cloud/android-release/key.properties" flutter build apk --release
```

Bump `version:` in `pubspec.yaml` first (the name is shown in Account; the build number must grow with every release),
then publish with `nestPrintbotBackend/infra/oracle/deploy/publish-apk.sh <apk> <version>` and update the website's
`ANDROID_APK`.
Last, `announce-update.sh <version> <build> ["what's new" ...]` (same folder) tells the installed apps: Settings → App version
offers the update (lib/features/update/). A Play Store build sets `PRINTBOT_STORE=play`, which leaves this out.

