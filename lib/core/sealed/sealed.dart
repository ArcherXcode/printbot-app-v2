// Legal documents: end-to-end encryption, document format and print layout, ported from the TypeScript library the
// web app uses (reactPrintbotDashboard/src/lib/sealed, tested there with `bun --no-env-file run test:unit`).
// Byte-compatible with it: test/sealed_test.dart checks the TypeScript's vectors and
// tool/sealed_interop.ts opens what this port seals.
library;

export 'crypto.dart';
export 'encoding.dart';
export 'layout.dart';
export 'payload.dart';
export 'unicode_nfc.dart' show toNfc;
