// Interop check: opens documents the Dart port sealed (test/fixtures/dart_sealed.json, written by
// test/sealed_test.dart) with the TypeScript library the web app and backend use. Prints OK or throws.
// Run from a folder without a .env: bun --no-env-file /path/to/flutterPrintbotApp/tool/sealed_interop.ts
import * as S from '../../nestPrintbotBackend/client-libs/sealed/index.ts';

const dir = new URL('../test/fixtures/', import.meta.url);
const input = JSON.parse(await Bun.file(new URL('dart_sealed.json', dir)).text());
for (const item of input.documents) {
  const { document } = S.openDocument({
    fileId: input.file_id,
    version: item.version,
    kind: item.sealed.kind,
    pageCount: item.sealed.page_count,
    nonce: item.sealed.nonce,
    ciphertext: item.sealed.ciphertext,
    signature: item.sealed.signature,
    authorSignPublicKey: input.author_sign_public_key,
    key: item.sealed.keys.find((k: S.WrappedKey) => k.device_id === input.reader.id),
    device: input.reader,
  });
  const expected = JSON.stringify(item.expected);
  const got = JSON.stringify(document.kind === 'pdf' ? { ...document, bytes: S.toBase64Url(document.bytes) } : document);
  if (got !== expected) throw new Error(`version ${item.version}: opened, but the document differs\n${got}\n${expected}`);
  console.log(`OK version ${item.version} (${document.kind})`);
}
