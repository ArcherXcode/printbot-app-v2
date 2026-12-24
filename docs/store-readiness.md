# Store readiness: Google Play and the App Store

State on 22 Dec 2026 (app 1.0.2+3). What the app already does for store review, what was checked, and what is still
needed from the owner or a Mac. Keep this in step with `ios/Runner/PrivacyInfo.xcprivacy`, `ios/Runner/Info.plist` and
`android/app/src/main/AndroidManifest.xml`.

## 1. What is in place

| Area | State |
| --- | --- |
| Dark theme | Neutral near-black (no deep blue): canvas `#080B13`, surfaces `#10151F`/`#161C2B`, hairline borders, page headers on the surface with a 1 px border (the voltrack header), cobalt only for actions. Native launch screens match (Android `values-night`, iOS `LaunchBackground` colour set). |
| Contrast | Every text colour is at least 4.5:1 on its backgrounds in light and dark. Page headers are on the surface, so their text, tags and icons use the same colours as the cards. |
| Tap targets | 48 dp minimum everywhere checked (Android's minimum; Apple's is 44 pt): buttons, icon buttons, switches, segmented controls, search fields, chips, tab bar, rail and sidebar rows. |
| Automated checks | `test/vendor_test.dart`, `test/orders_test.dart`, `test/discovery_test.dart` run Flutter's `textContrastGuideline`, `androidTapTargetGuideline`, `iOSTapTargetGuideline` and `labeledTapTargetGuideline` on the shop board, earnings, print ticket, prices, customer orders, order, notifications, help, payments, Shops home and a shop's page, in light and dark; each also renders at 200% text without overflow. |
| Phones, tablets, foldables | Window size classes (`lib/ui/adaptive.dart`): bottom tab bar below 600 dp; a side navigation rail from 600 dp; list–detail (orders beside the open order, the shop board beside the print ticket) from 840 dp or across a vertical fold, split at the fold; content kept off hinges that hide pixels; single-pane screens centred at 720 dp with full-width headers. No orientation lock; resizable. Checked on the Pixel 7, Pixel Tablet and Pixel Fold emulators (folded and unfolded, light and dark) and phone landscape. |
| Android hardware | Location, GPS, camera, touchscreen and fingerprint declared `required="false"`, so Play doesn't hide the app on tablets or Chromebooks without them. |
| Android permissions | `INTERNET`, `ACCESS_COARSE_LOCATION`/`ACCESS_FINE_LOCATION` (foreground only, shops near you), `USE_BIOMETRIC` (plus `USE_FINGERPRINT` from local_auth), `POST_NOTIFICATIONS`, and the plugins' `ACCESS_NETWORK_STATE`, `VIBRATE`, `WAKE_LOCK`, FCM `c2dm.RECEIVE`. No storage, photo/video, camera, SMS, call-log or `QUERY_ALL_PACKAGES` permissions: photos come from the system photo picker and the camera opens through the system camera app. |
| SDK levels | `targetSdk 36`, `compileSdk 37`, `minSdk 24`: meets Play's target-API requirement. |
| Data on the phone | An encrypted (SQLCipher, AES-256) copy of what the app last showed, for offline use: orders, the pickup code of a ready order, notifications, support requests, the active chat, the shop's board, earnings and settings; never files, legal documents, passwords, bank/tax or payment details; admins keep nothing. Key in the Keystore; deleted at sign-out, account switch and account deletion; pruned after 30 days. `android:allowBackup="false"` plus backup and data-extraction rules that exclude everything (no cloud backup, no device-to-device transfer). See [offline.md](offline.md). |
| Account deletion | In the app: Settings → Account → Edit profile → Delete account (asks for the password; shops close their shop account the same way). On the web: https://www.printbot.cloud/delete-account. |
| iOS | Purpose strings for location (when in use), camera, photo library and Face ID; `PrivacyInfo.xcprivacy` (no tracking; data types below; UserDefaults `CA92.1`, file timestamps `C617.1`) added to the Runner target's resources; iPad supports all four orientations (multitasking); launch screen uses the brand colour in light and the neutral dark in dark mode; 1024 pt App Store icon is opaque. |
| Release builds | `PRINTBOT_SIGNING_PROPERTIES=".../key.properties" flutter build appbundle --release` gives `build/app/outputs/bundle/release/app-release.aab` (70 MB, signed with the release key, SHA-256 `1D:9D:C7:39…`). The website keeps using `flutter build apk --release --split-per-abi`. |

## 2. Google Play Console

**Before the first upload, decide these (owner):**

1. **Version codes.** The website's split APKs use `1000 × ABI + build` (arm64 1.0.2 = 2003). An AAB built from `1.0.2+3` has version code 3, so a phone with the website APK can't update to the Play version (lower code). Give Play builds a build number above every website APK (for example `1.0.3+5000`), and keep the website APKs below it, or stop publishing website APKs once Play is live.
2. **Play App Signing key.** Play re-signs apps with its own key by default, so Play installs and website installs would no longer update each other. To keep them interchangeable, upload the existing release key as the app signing key when enrolling (Play Console's "use my own key" with the PEPK tool). Otherwise plan for website users to uninstall once.
3. **Target audience.** The app takes payments and (optionally) location. Choosing "18 and over" avoids the Families policy; students under 18 can still use the web app. If under-18s should be in scope, the Families requirements apply.

**Data safety form** (what the app actually sends; all encrypted in transit over HTTPS; users can request deletion in the app and on the web):

| Data type | Collected | Shared | Optional | Purpose |
| --- | --- | --- | --- | --- |
| Name, email address, phone number | Yes | With the print shop that takes the order (name and phone) | No (account) | App functionality, account management |
| Address | Yes (profile, shop address for shops) | No | Yes | App functionality |
| Approximate and precise location | Yes, sent with shop searches; not stored against the account | No | Yes (the customer can pick an area instead) | App functionality |
| Photos; files and docs | Yes (uploaded to print) | With the chosen print shop | Yes | App functionality |
| Purchase history | Yes (orders) | With the print shop for its orders | No | App functionality |
| Payment info | Entered in Razorpay's checkout, not stored by PrintBot | With Razorpay (payment processor) | Only when paying | App functionality |
| In-app messages | Yes (support conversations) | No | Yes | Customer support |
| Device or other IDs | Yes (push token) | No | Yes (notifications) | App functionality |

No ads, no analytics or crash-reporting SDKs, no data sold, no tracking. The offline copy on the phone (docs/offline.md) is the same data, kept on the device and encrypted, so it adds nothing to the form; "Data is encrypted in transit" stays yes, and the privacy policy should mention the copy (wording in offline.md).

**Other declarations:** Ads: none. Content rating (IARC): a utility/shopping app with no user-generated public content, no violence, no gambling; users pay for physical services. Financial features: none offered (payments for print services only). News, health, government: no. Location permission: foreground only, no declaration form needed.

**App access for review:** Play's reviewers and the pre-launch crawler need a working sign-in: create a dedicated production customer account (and a shop account if shop screens should be reviewed), add the credentials under App content → App access, and note that payments are live (reviewers shouldn't pay).

**Pre-launch report:** expect it to run on phones, tablets and foldables. The contrast and touch-target checks it reports are covered by the tests above; without App access credentials it only sees the sign-in screen.

**Store listing (owner):** app name, short description (80 characters), full description (4,000), 512 × 512 icon, 1024 × 500 feature graphic, at least 2 phone screenshots plus 7-inch and 10-inch tablet screenshots (for tablet visibility), privacy policy https://www.printbot.cloud/privacy-policy, support email support@printbot.cloud, category (Productivity or Shopping).

## 3. App Store Connect

**Needs a Mac** with the current Xcode (Apple requires the current SDK for uploads), an Apple Developer Program membership, and the iOS Firebase file (`ios/Runner/GoogleService-Info.plist`, git-ignored) for push. Nothing for iOS has been built or run yet: everything below was prepared on Linux.

**Decide before creating the App Store record (owner):**

- **Bundle ID.** The iOS project uses `cloud.printbot.printbot`; Android uses `cloud.printbot.app`. The bundle ID can't change once the record exists, so switch it now if it should match.

**On the Mac:**

1. Open `ios/Runner.xcworkspace`, set the team and automatic signing, confirm `PrivacyInfo.xcprivacy` shows under Runner → Build Phases → Copy Bundle Resources and the launch screen looks right in light and dark.
2. Push: add the Push Notifications capability (`aps-environment`), create an APNs key (.p8) for the server (`APNS_KEY_P8_FILE` on the API server is still missing), and add the Firebase iOS file.
3. Share to PrintBot: `receive_sharing_intent` needs a Share Extension target and an App Group on iOS; until they exist, sharing files into PrintBot works on Android only.
4. Run on iPhone and iPad simulators (including iPad split view and Stage Manager), then archive and upload with Xcode or `flutter build ipa`.

**Export compliance:** the app implements standard encryption itself (AES-256-GCM, X25519, Ed25519, HKDF and HMAC-SHA256 via the `cryptography` package) for end-to-end encrypted legal documents, in addition to HTTPS. Saying it uses no non-exempt encryption would be wrong, so `ITSAppUsesNonExemptEncryption` is left out of Info.plist and App Store Connect asks on each build: answer that the app uses encryption, with standard algorithms rather than only Apple's. It qualifies as mass-market encryption (US EAR 740.17(b)(1)): no documents to upload to Apple, but an annual self-classification report to the US Bureau of Industry and Security is required, and distributing in France may need the French encryption declaration. Once the answers are settled they can be put in Info.plist to stop the prompt.

**App privacy (nutrition labels):** the same data types as `PrivacyInfo.xcprivacy`: name, email, phone number, physical address, precise location (not linked), photos or videos, other user content (files), purchase history, customer support, device ID; all for App Functionality, none for tracking.

**App Review notes:**

- Printing is a physical service used outside the app, so paying through Razorpay instead of in-app purchase is allowed (guideline 3.1.3(e)).
- Account deletion is in the app (Settings → Account → Edit profile → Delete account), as required (5.1.1(v)).
- Sign in with Apple isn't required: there is no third-party or social sign-in (4.8).
- Provide a demo customer account on production with an order to look at, and explain that payments are live, collection happens at the shop counter with the 6-digit pickup code, and location is optional.
- The app is universal (iPhone and iPad): iPad screens must look complete (the adaptive layouts above), and every orientation works.

**Store listing (owner):** name, subtitle, description, keywords, support URL https://www.printbot.cloud/contact, privacy policy URL, age rating questionnaire, screenshots for 6.9-inch iPhone and 13-inch iPad, App Review contact.
