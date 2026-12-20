// Legal documents: end-to-end encryption, document format and print layout, ported from the TypeScript library the
// web app, the backend and the Expo app share (nestPrintbotBackend/client-libs/sealed, tested there with
// `bun test tests/sealed`). Byte-compatible with it: test/sealed_test.dart checks the TypeScript's vectors and
// tool/sealed_interop.ts opens what this port seals.
library;

export 'crypto.dart';
export 'encoding.dart';
export 'layout.dart';
export 'payload.dart';
export 'unicode_nfc.dart' show toNfc;
