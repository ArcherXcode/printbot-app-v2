# Porting expoPrintbotApp to Flutter

Started 18 December 2026. **On 20 December 2026 this app replaced the Expo app as PrintBot's mobile app**, after every
screen and flow was ported and tested on the device. The Expo app was removed from the workspace and archived, with all
its uncommitted work, in `~/printbot-archive/expoPrintbotApp-2026-12-20.tar.gz` (see `~/printbot-archive/README.txt`;
extract it next to this folder to read the sources that comments and tests here cite as `expoPrintbotApp/...`). The
backend is unchanged: `../nestPrintbotBackend/docs/api-contract-v2.md`.

**Goal (19 December 2026): a 1:1 port.** Every screen of every role (customer, shop, admin) looks and behaves like the
Expo app, including the 18 December features (shop prices and stationery editor, payout holds). On top of that the
Flutter app adds motion: page transitions, success checks, a shake on refused forms, rows that fade in. Rules for
anyone porting a screen are in `PORTING_RULES.md`.

## How the app is built

| Part | Where | Notes |
| --- | --- | --- |
| Design tokens, light and dark | `lib/core/theme/` | Colours, service colours, spacing, radii and type scale from `lib/theme/tokens.ts`; Inter bundled (OFL). Account → Appearance follows the phone or forces light/dark. Since 23 December 2026 the tokens are runtime values (`PbDesign`, `context.design`, `context.radii`, `context.gutter`): the built-in design is the app as it shipped |
| Design files (appearance over the air) | `lib/core/design/` | Signed design files from our own API change colours, sizes, type, component styles and optional sections without a store build: verified (Ed25519, trusted keys), kept, applied at a safe moment, with a crash guard. Data only, never code. Release builds trust the production key `d3fe02bc9baf5afd` only: `docs/design-files.md` |
| Kit | `lib/ui/` | A file-by-file translation of `expoPrintbotApp/components/ui`: text, buttons, fields, chips, segmented control, lists, cards, banners, sheets, brand header, tab bar, pickup ticket, timeline, step tracker, dialogs, toasts. Barrel: `lib/ui/ui.dart` |
| Motion | `lib/ui/foundation.dart`, `feedback.dart`, `transitions.dart` | 150–200 ms ease-out, press scale 0.98, sheets 250 ms, no bounce. Pages slide in from the right (the outgoing page drifts and dims); modals slide up. `SuccessCheck`, `Shake`, `StaggeredIn`, toasts with haptics. Everything is instant with Reduce Motion |
| API client | `lib/core/api/` | Same envelope, error messages and domain codes (`reason`), one refresh at a time, retry after a 401, 429 with `Retry-After` |
| Session | `lib/core/auth/session.dart` | Access token in memory; the refresh cookie in secure storage, sent back on `/auth/*`; restore at startup; sign-out |
| Biometric unlock | `lib/core/auth/biometrics.dart` | `local_auth`. Offered after a password sign-in; with it on, a stored session opens locked ("Welcome back, Ananya" · "Unlock with your fingerprint" · "Sign in with password instead"); another account never inherits it; nothing secret is stored |
| Order links | `lib/core/order_link.dart` | `expoprintbotapp://order/<id>` (the Expo app's scheme, used by notifications and Live Activities) opens the order for the signed-in role: customers in the Orders tab, shops on the print ticket, admins on the admin order; it waits for sign-in or unlock and survives a cold start |
| Push notifications | `lib/core/push/` | `firebase_messaging` + `flutter_local_notifications`. The Expo app's `orders` and `new-orders` channels (same names, importance, vibration), registration once per person after sign-in, foreground pushes on their channel, taps to the same screens as Expo, unregistering at sign-out, Account → Notifications. Firebase switches on only when `android/app/google-services.json` exists (as Expo); it needs a client for `cloud.printbot.app.flutter` too, for debug builds |
| Home-screen shortcuts | `lib/core/quick_actions.dart` | `quick_actions`. Four per role, as Expo's, with "Pickup code" first while a customer's order is ready; the Expo app's adaptive `shortcut_<id>` icons; a shortcut used while locked opens after unlock |
| Share to PrintBot | `lib/core/share/shared_files.dart` | `receive_sharing_intent`. PDFs, Word and photos shared from other apps open "Print shared files" for a signed-in customer, with the same checks and messages as Expo (type, 50 MB, 10 files) |
| Sign-out | `lib/features/session_cleanup.dart` | As Expo's `session-cleanup.ts`: the checkout draft, legal-document names and opened shared files go, and every cached query is dropped, so the next account starts clean |
| Routes | `lib/core/router.dart` | go_router; one `StatefulShellRoute` per role (customer: Shops/Orders/Account; shop: Board/Earnings/Account; admin: Overview/Shops/Orders/Money/More); every role only reaches its own screens |
| Legal documents (end-to-end encrypted) | `lib/core/sealed/`, `lib/screens/secure/` | Dart port of `nestPrintbotBackend/client-libs/sealed`, checked byte for byte against vectors made by the TypeScript code (`test/fixtures/sealed_vectors.json`) and the other way round (`tool/sealed_interop.ts`) |

## Screen map

`✓` ported 1:1, `~` ported with a noted difference, `·` not yet.

| Expo route | Flutter | Status |
| --- | --- | --- |
| `(public)/gettingStarted`, `login`, `twoFactor` | `screens/public/welcome.dart`, `login.dart`, `two_factor.dart` | ✓ (sign-in also has the biometric unlock variant) |
| `(public)/signupSelect`, `signupUser`, `signupVendor` | `signup_select.dart`, `signup_user.dart`, `signup_vendor.dart` | ✓ "Use my current location" fills the address from the platform geocoder, field for field as Expo |
| `(public)/requestResetPassword`, `confirmResetPassword` | `request_reset.dart`, `confirm_reset.dart` | ✓ |
| `(legal)/*` | `screens/legal/policy.dart` | ✓ |
| `(tabs)/(home)/home` | `screens/customer/home.dart` | ✓ place search, states and cities, sort, recent shops, ready-order card |
| `(checkout)/vendor/[vendorId]` | `shop.dart` | ✓ |
| `(checkout)/files`, `options`, `pages`, `photo`, `review`, `pay`, `success`, `share` | `files.dart` … `share.dart` | ✓ crop is drawn in Flutter (Expo used Android's crop screen); page previews load pdf.js like Expo |
| `(checkout)/your-document`, `(more)/document-editor`, `sealed/[id]`, `secure-devices` | `your_document.dart`, `screens/secure/*` | ✓ encryption runs off the main thread; new devices are named "Android phone"/"iPhone" (no model name without a plugin) |
| `(tabs)/(orders)/orders`, `[id]` | `orders.dart`, `order_detail.dart` | ✓ polls every 10 s until final, only while showing |
| `(notifications)`, `(support)/*`, `(more)/payments` | `notifications.dart`, `support*.dart`, `payments.dart` | ✓ |
| `(tabs)/(account)/account` (all roles) | `account.dart` | ✓ |
| Shop: board, `vendor-order`, `order-file`, earnings, `past-orders`, `offers`, `prices`, `stationery` | `screens/vendor/*` | ✓ |
| Admin: overview, shops, orders, money, more (audit, coupons, customers, fees, system, tickets), `admin-*/[id]` | `screens/admin/*` | ✓ |

## Checked on the Android emulator (19 December 2026)

Against the local stack, side by side with the Expo build on the same emulator:

- Customer: welcome, sign-in, Home (location sheet, Bengaluru, shop list), shop page, Files (system picker, a refused
  Word file), Options, Review, the mock Razorpay checkout and "Order sent"; Orders, order detail with pickup code,
  Account. Payment to order works end to end.
- Shop: the order just placed appears on the board; its print ticket with the earning breakdown; Earnings (to the
  paisa), Account, Prices and services.
- Admin: Overview, Shops, Orders, Money, More.
- Platform: an order link (app open and cold start); the notification permission prompt after sign-in and both
  channels; home-screen shortcuts for shop and customer (Verify code, Earnings from a cold start, Pickup code), the
  menu clearing at sign-out. Real push delivery is not tested here: it needs Firebase, which contacts Google.

## Device test of every flow (20 December 2026)

Run end to end on the emulator against the local stack (demo database snapshotted first and restored afterwards):
customer and shop sign-up with admin approval, password reset, two-step sign-in, the order cycle (accept, print,
ready, new pickup code, wrong then right code, collected, rating), a rejected order and its refund, admin refunds,
coupons and a support ticket, a legal document between two secure devices, a photo order through the crop screen,
share-to-print, biometric unlock. Six bugs were found and fixed (each with a regression test):

- a red error screen when a shop signed out and back in (four shop screens created a controller in `dispose`);
- an error frame after a correct two-step code (the route lost its challenge);
- the photo editor's layout failing while the photo was still being measured;
- a PDF shared from the Files app never uploading (receive_sharing_intent hands over paths the app can't read;
  `MainActivity.kt` copies such files into the cache first);
- sharing a single file opening "Page not found" (Flutter read the share as a link; `MainActivity.kt` drops it);
- a shared .txt dropped silently, and file names with "%" breaking the share.

Also fixed after the run: requests sent without a token right after sign-out (the cache was dropped while the old
screens were still closing), and the fingerprint sheet now reads as Expo's ("Unlock PrintBot", "Use password").
Not testable with the demo data: payout holds and marking a payout paid (there are no settlements yet).
- Layout differences found there are fixed in the kit (dialog buttons, card outlines, disabled buttons, labels that
  borrow padding, right-aligned times, the Android switch, clipped shadows, tab bar height, narrow space before am/pm).

## Packages

| Expo | Flutter | State |
| --- | --- | --- |
| expo-router | go_router | in use |
| zustand + TanStack Query | flutter_riverpod | in use |
| expo-secure-store | flutter_secure_storage | in use |
| AsyncStorage | shared_preferences | in use (place, recent places, appearance, biometric preference; tokens stay in secure storage) |
| react-native-webview | webview_flutter | in use (Razorpay checkout page) |
| expo-image-picker / expo-document-picker | image_picker / file_picker | in use |
| expo-web-browser / Linking | url_launcher | in use |
| expo-location | geolocator | in use (the platform location service, no Google consent screen) |
| expo-location `reverseGeocodeAsync` | geocoding | in use on sign-up (Android's own geocoder, as Expo; 15 s limit because the package never answers on an Android 13+ geocoder error) |
| expo-local-authentication | local_auth | in use (Android: `FlutterFragmentActivity`, `USE_BIOMETRIC`, AppCompat launch theme) |
| expo-share-intent | receive_sharing_intent | in use (Android `SEND`/`SEND_MULTIPLE` filters, `singleTask`) |
| expo-image-manipulator (crop) | `image` (pure Dart) | in use: the crop screen is drawn in Flutter and the crop runs in an isolate |
| tweetnacl / pdf-lib (sealed documents) | cryptography, pdf | in use |
| expo-notifications (FCM, APNs) | firebase_messaging, flutter_local_notifications | in use on Android (off until `google-services.json` is added); iOS written, untested |
| expo-quick-actions | quick_actions | in use |
| expo-updates (EAS Update) | none built in; Shorebird is a paid third party | decide |
| Live Activity | keep the Swift widget; a method channel replaces the Expo module | to port |

## Decisions and risks

- **Payments**: the WebView checkout is kept, so the local mock and the existing tests work unchanged. Razorpay's
  native Flutter SDK is an option later; it changes the flow and needs Razorpay test keys.
- **Over-the-air updates**: Flutter has nothing like EAS Update. Without Shorebird, every fix ships through the stores.
  Appearance changes don't (owner decision, 23 December 2026): they come as signed design files from our own API
  (`docs/design-files.md`); store builds only when dependencies or SDKs change. The version shown in Account comes from
  `flutter build --build-name` (`appVersion` in `lib/core/format.dart`); design files are targeted by it.
- **Store identity**: release builds use `cloud.printbot.app` (nothing is in the stores yet). Debug builds are
  `cloud.printbot.app.flutter` ("PrintBot (Flutter)").
- **Release build** (22 December 2026): signed with the release key kept outside the repository, the PrintBot icon from
  the Expo app (adaptive + themed, legacy square and round), and Firebase per build type (git-ignored). How: README,
  "Release build". The 1.0.0 APK is published on `https://downloads.printbot.cloud`; nothing is in the stores yet.

## Tests

`flutter test` (370 tests) runs unit tests for the ported logic (fees to the paisa, page ranges, coupons, status wording, board
grouping, opening hours, places cache, sealed-document vectors) and widget tests that render every screen against a
faked API and walk through the main actions.

## Still to do

0. **Before 1.0.6** (design files, `docs/design-files.md` "Before 1.0.6"): the production design signing key exists
   (generated on the API server 23 December 2026, `d3fe02bc9baf5afd`, already in `productionDesignKeys`); set
   `DESIGN_SIGNING_KEY_FILE` on the server, build 1.0.6, then switch on the `app-design` route group.
1. Live Activity (iOS, needs a Mac).
2. Play Store listing (an app bundle with `flutter build appbundle`, the same key as upload key) when wanted.
3. iOS on a Mac.
