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
  formatting, and `sealed/` (the end-to-end encryption library for legal documents)
- `lib/data/`: models and endpoints
- `lib/ui/`: the kit, a file-by-file translation of `expoPrintbotApp/components/ui` (text, buttons, fields, lists,
  cards, sheets, dialogs, brand header, pickup ticket, timeline, toasts, motion); import `lib/ui/ui.dart`
- `lib/features/`: state and API calls shared by several screens (checkout, discovery, orders, auth, fees, legal)
- `lib/screens/`: one folder per role (`public`, `customer`, `vendor`, `admin`, `secure`, `legal`), one file per Expo
  route; `shell.dart` has the tab bars
- `test/`: unit and widget tests; `test/fixtures/sealed_vectors.json` and `tool/sealed_interop.ts` check the
  encryption against the TypeScript library (`bun --no-env-file tool/sealed_interop.ts`)
- `PORTING_RULES.md`: how a screen is ported (Expo → kit mapping, motion rules)
