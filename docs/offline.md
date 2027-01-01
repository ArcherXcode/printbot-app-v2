# Offline: what the app keeps on the phone

When the internet goes down, the app keeps working for reading: it shows what it last fetched, from an encrypted
database on the phone, under a banner that says so ("You're offline · showing what was saved at 7:25 pm"). Anything
that would change an order or move money waits for the connection and says why. When PrintBot answers again, the
screens refresh by themselves.

Code: `lib/core/offline/` (store, policy, read-through, network state), `lib/features/offline/offline.dart` (banner,
refused actions, the watcher at the app's root). Added 23 Dec 2026.

## What the person sees

- **Opening the app offline.** A customer or shop owner who was signed in opens on their saved data (the session
  restores from the saved profile; `SessionState.offline`). As soon as PrintBot answers, the app gets a fresh token
  with the stored refresh cookie and reloads the profile; a refused cookie signs out as before. Admins land on the
  sign-in screen as before (nothing of theirs is kept). Biometric unlock still comes first when it is on.
- **The banner.** On the screens with saved data: Shops home, Orders, an order, Notifications, Help, Account, a shop's
  page, the shop board, a print ticket, Earnings, and a chat. "You're offline" when the phone has no network; "Can't
  reach PrintBot" when it has one but PrintBot doesn't answer. The time is when the oldest data on that screen was
  saved ("7:25 pm", "yesterday, 7:25 pm", "20 Dec, 7:25 pm"). A screen with nothing saved shows its usual "Couldn't
  load …" message.
- **Refused, never queued.** Paying (the Pay button is off, with "You're offline. Paying needs an internet
  connection."), uploading (the file says so and can be retried), a new pickup code, accepting / starting / marking
  ready / handing over / rejecting an order (buttons off, a hint on the print ticket), opening or closing the shop,
  ending a chat, marking notifications read. Each tells the person what happened ("Nothing was charged", "Nothing was
  changed"). Nothing that moves money or changes an order is ever queued. Chat messages are the one thing that waits:
  the chat already keeps unsent messages and sends them (same `client_id`, never twice) once it reconnects.
- **Back online.** Detected by any API answer, by the phone's network coming back (connectivity_plus) followed by a
  quiet `GET /health`, and by a check every 15 s while offline and the app is in front. Then the saved data is
  replaced, screens that failed load again, and an offline-opened session becomes a real one.

## What is kept, and for how long

One SQLCipher database for the signed-in account. Read-through: the saved copy shows at once, the network's answer
replaces it and is saved; a 403/404 for something saved deletes it.

| Kept | For | Limit |
| --- | --- | --- |
| Profile (`GET /users/me`; a shop's profile without bank or tax details) | customers, shops | 1 |
| Order lists (`GET /orders/history`, unsearched) and Home's orders in progress | customers | 20 lists |
| Order details: status, items (names, pages, settings), prices, shop, timeline, refund, review | customers | 100 orders |
| Pickup code of a ready order (`code`, `valid_until`), kept apart from the order; never on a shop's phone | customers | while ready and valid |
| Notifications (`GET /notifications/history`) | customers, shops | 3 lists |
| Support requests list (`GET /support/tickets`) | customers, shops | 1 |
| Nearby shops (first page per service filter) and shops opened (detail and price list) | customers | 8 lists, 40 shops |
| The active chat: the conversation and its latest 100 messages; the chat's configuration | customers, shops | 1 |
| Shop board (open orders) and print tickets opened (no files) | shops | 1 board, 200 orders |
| Earnings: dashboard, payout summary, first page of payouts, recent payments (no bank details) | shops | 1 each |
| Shop settings as shown: services, stationery | shops | 1 each |

Everything older than **30 days** without a refresh is deleted (when the database opens, and when an old entry is
read); each kind keeps only its newest entries up to the limit above. The pickup code goes as soon as any answer shows
the order no longer ready (collected, refunded, closed), and is not shown once its validity has passed.

**Never kept**, at any depth of any answer (`scrubForCache` in `lib/core/offline/cache_policy.dart`, tested field by
field): files and document contents, any link (`*_url`), legal (sealed) documents and their cryptography (`nonce`,
`ciphertext`, `keys`, `signature`, `*_key`), tokens and passwords, one-time codes other than the separately kept pickup
code, bank and KYC data (`bank*`, `ifsc`, `account_number`, `gstin`, `pan_number`, `aadhaar`, `upi*`, `kyc*`), payment
secrets and identifiers (`razorpay_*`, `card*`, `idempotency_key`), and any string over 16 KB. Admin data is never
kept: an admin's sign-in deletes any copy on the phone and opens none. Searches are not kept.

## Encryption

- **SQLCipher 4** (AES-256 in CBC mode for every page, HMAC-SHA512 per page, random IV per page) through
  `sqflite_sqlcipher` 3.4.1, which uses Zetetic's `net.zetetic:sqlcipher-android` 4.10.0 from Maven Central on
  Android (arm64-v8a, armeabi-v7a, x86_64) and SQLCipher on iOS. `secure_delete` is on, so deleted rows are
  overwritten.
- **The key** is 32 bytes from `Random.secure()`, made the first time an account's database is created, and given to
  SQLCipher as a raw key (`x'…'`), so no passphrase derivation is involved. It is stored only in
  `flutter_secure_storage` (Android Keystore-backed encryption; the iOS Keychain), never logged and never in a backup.
  The database file is `offline-<first 32 hex digits of SHA-256 of the account id>.db` in the app's private databases
  folder; the account id itself is kept beside the key in the secure storage, to know whose copy it is.
- **Fail closed.** The app checks `PRAGMA cipher_version` after opening: without SQLCipher it deletes the file and keeps
  nothing (it never writes a plain SQLite file). A key that can't be read (for example after the Keystore was reset)
  or a file the key doesn't open: the file is deleted and a new empty one is made with a new key.
- **Backups.** `android:allowBackup="false"`, plus `res/xml/data_extraction_rules.xml` (Android 12+: cloud backup and
  device-to-device transfer exclude every domain) and `res/xml/backup_rules.xml` (Android 11 and earlier). The session,
  the secure storage and the database stay on the phone; the key never leaves the Keystore anyway.

**App size.** SQLCipher brings its own native library (with OpenSSL's crypto). Release split APKs of 1.0.5 before and
after (`flutter build apk --release --split-per-abi`, 23 Dec 2026): arm64-v8a 26.95 → 32.33 MB (+5.4 MB, +20%),
armeabi-v7a 25.27 → 29.06 MB (+3.8 MB, +15%), x86_64 28.58 → 34.60 MB (+6.0 MB, +21%). Almost all of it is
`libsqlcipher.so` (5.2 / 3.6 / 5.7 MB), stored uncompressed like every native library in these APKs; it compresses to
about 2.3 MB (arm64), which is roughly what a Play Store download would add. The Dart code and classes add about
0.25 MB.

**iOS (not built yet).** The plugin links SQLCipher on iOS too. Before an iOS release: keep the database out of iCloud
backups (`NSURLIsExcludedFromBackupKey` on the file, or a folder excluded from backup) and store the key with a
`…ThisDeviceOnly` Keychain accessibility, so neither leaves the phone, as on Android.

## When it is deleted

The database, its key and the account record are deleted (`OfflineStore.wipe`) on:

- **sign-out** (also offline: the copy goes even if the server can't be told),
- **account switch** (opening another account's database deletes the previous one first; there is never more than
  one on the phone),
- **account deletion** and closing a shop's account (before the next screen shows),
- **an expired or refused session** (the refresh cookie is refused),
- **"Sign in with password instead"** on the unlock screen,
- **a start with no session** (a leftover from an interrupted sign-out),
- **an admin signing in**.

An answer that arrives after any of these is not written (each write carries the database generation it started
with).

## Tests

- `test/offline_test.dart`: the store (key format and where it lives, per-account separation, wipe, unreadable or wrong
  key, admins, pruning by age and count, what is never stored, kinds per role), the read-through (saved copy first,
  network first later, errors, 404 deletes, refresh when back online), the pickup code, opening the app offline (and
  becoming online), and the screens offline (banner, saved data, refused actions) in light and dark, with Flutter's
  contrast and tap-target checks and at 200% text.
- `integration_test/offline_store_test.dart`, on a phone or emulator
  (`flutter test integration_test/offline_store_test.dart -d emulator-5554`): the real SQLCipher database is not an
  SQLite file, has no plain text in it, and does not open without its key, with an empty key, with another key or with
  the key used as a passphrase; switching accounts and wiping delete the files; pruning and scrubbing on the real
  tables.

## The web app

Not changed by this: the web app (and the cPanel) keep nothing offline. Offline, they show their usual "couldn't
load" errors; nothing is queued there either.

## For the website's privacy page

Suggested wording for the "Data stored on your device" part of https://www.printbot.cloud/privacy-policy:

> **On your phone.** So you can see your orders without an internet connection, the PrintBot app keeps a copy of what
> it last showed you: your profile, your orders (status, items, prices, shop and timeline), the pickup code of an
> order that is ready, your notifications, your support requests and your current chat; for shop owners, their order
> board, the orders they opened, their earnings and payout summaries and their shop settings. This copy is encrypted
> on your phone (AES-256) with a key kept in your phone's secure hardware-backed storage, and is never included in
> phone backups or transfers to a new phone. It never contains your files or documents, legal documents, passwords,
> bank or tax details or payment details. Anything not refreshed for 30 days is deleted, a pickup code is deleted
> once the order is collected or refunded, and the whole copy is deleted when you sign out, switch accounts or delete
> your account. Admin accounts keep nothing on the phone. The web app keeps no such copy.

The store listings' data-safety answers don't change (this is data the app already collects, kept on the device and
encrypted); `docs/store-readiness.md` notes it.
