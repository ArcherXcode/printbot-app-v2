import 'package:flutter/foundation.dart';

/// The Ed25519 public keys whose design files this build applies (backend docs/design-files.md, "Signing"): key id →
/// 32-byte public key in base64. The key id is the first 8 bytes of SHA-256 of the public key, in hex (16 characters),
/// exactly as `printbot design public-key` prints them on the API server.
///
/// To trust a new key: add its line here (keep the old one while phones may still get files signed with it), build and
/// ship; only then change the server's key (docs/design-files.md, "Rotation"). A file signed with a key that isn't
/// listed is ignored, and the app keeps its cached file or the built-in design.

/// PRODUCTION keys, the only ones release builds trust: the key the owner generated on the API server on 23 December 2026
/// (`printbot design keygen --private-key-file /srv/printbot/secrets/design-signing.key`; `printbot design public-key`
/// prints this pair). The private half is only on the server and in the owner's secrets: the app never needs it.
const Map<String, String> productionDesignKeys = {
  'd3fe02bc9baf5afd': '5J4OVm4d5hK3RmSrBDlZTRf3+MWOcbA61TxL+QkNm/A=',
};

/// DEBUG BUILDS ONLY (trusted alongside the production key): the local test key of the app-design run (`printbot design
/// keygen` into a scratch file; the private half never left that machine). Never trusted by profile or release builds
/// ([trustedDesignKeys]).
const Map<String, String> debugDesignKeys = {
  '633c2853e91b46bd': 'bashE6iIx+38QL0JzXfKN/DKUr322WbspdOC4pom6h8=',
};

/// What this build trusts: production keys, plus the debug keys in debug builds. `kDebugMode` is a constant, so a
/// release build doesn't even contain [debugDesignKeys].
Map<String, String> get trustedDesignKeys => kDebugMode ? {...productionDesignKeys, ...debugDesignKeys} : productionDesignKeys;
