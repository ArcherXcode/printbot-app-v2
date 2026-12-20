import 'dart:convert';

enum Role { user, vendor, admin }

/// Reads the claims the app needs from an access token. The server checks the signature; the app only routes on it.
class JwtClaims {
  const JwtClaims({required this.subject, required this.role, required this.expiresAt});

  final String? subject;
  final Role? role;
  final DateTime? expiresAt;

  static JwtClaims? tryParse(String? token) {
    if (token == null) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, dynamic>;
      final exp = payload['exp'];
      return JwtClaims(
        subject: payload['sub'] as String?,
        role: roleFrom(payload['role']),
        expiresAt: exp is num ? DateTime.fromMillisecondsSinceEpoch((exp * 1000).round()) : null,
      );
    } catch (_) {
      return null;
    }
  }

  bool expiresWithin(Duration margin) => expiresAt != null && expiresAt!.isBefore(DateTime.now().add(margin));
}

Role? roleFrom(Object? value) {
  switch (value is String ? value.toUpperCase() : null) {
    case 'USER':
      return Role.user;
    case 'VENDOR':
      return Role.vendor;
    case 'ADMIN':
      return Role.admin;
    default:
      return null;
  }
}
