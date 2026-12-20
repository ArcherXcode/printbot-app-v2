import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_client.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/token_store.dart';
import 'package:printbot/core/format.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/features/checkout/quote.dart' show withCoupon;

String _jwt(Map<String, Object> claims) =>
    'x.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.y';

void main() {
  group('refresh cookie', () {
    test('sign-in: the legacy root cookie is cleared, the scoped one wins', () {
      final headers = [
        'refresh_token=; Max-Age=0; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT',
        'refresh_token=abc.def; Max-Age=2592000; Path=/v1/api/auth; HttpOnly; Secure; SameSite=Strict',
      ];
      expect(TokenStore.refreshTokenFromSetCookie(headers), 'abc.def');
    });

    test('sign-out clears it', () {
      expect(TokenStore.refreshTokenFromSetCookie(['refresh_token=; Max-Age=0; Path=/v1/api/auth']), '');
    });

    test('no refresh cookie means no change', () {
      expect(TokenStore.refreshTokenFromSetCookie(['other=1; Path=/']), isNull);
      expect(TokenStore.refreshTokenFromSetCookie(null), isNull);
    });

    test('folded headers are split', () {
      expect(
        TokenStore.refreshTokenFromSetCookie(['refresh_token=; Max-Age=0; Path=/, refresh_token=new1; Path=/v1/api/auth; HttpOnly']),
        'new1',
      );
    });
  });

  group('envelope', () {
    test('success returns data', () {
      expect(ApiClient.parseEnvelope(status: 200, body: '{"success":true,"data":{"a":1}}'), {'a': 1});
    });

    test('domain codes become the reason, the HTTP status the code', () {
      expect(
        () => ApiClient.parseEnvelope(status: 409, body: '{"success":false,"error":{"code":"SHOP_CLOSED","message":"Closed right now."}}'),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'HTTP_409')
            .having((e) => e.reason, 'reason', 'SHOP_CLOSED')
            .having((e) => e.message, 'message', 'Closed right now.')),
      );
    });

    test('validation messages are joined', () {
      expect(
        () => ApiClient.parseEnvelope(status: 400, body: '{"success":false,"error":{"code":"HTTP_400","message":["a is wrong","b is wrong"]}}'),
        throwsA(isA<ApiError>().having((e) => e.message, 'message', 'a is wrong\nb is wrong').having((e) => e.reason, 'reason', isNull)),
      );
    });

    test('nginx 429 with Retry-After and no JSON', () {
      expect(
        () => ApiClient.parseEnvelope(status: 429, body: '<html>', retryAfter: '3'),
        throwsA(isA<ApiError>().having((e) => e.retryAfterSeconds, 'retry', 3).having((e) => e.message, 'message', contains('3 seconds'))),
      );
    });

    test('a 200 that says success:false is an error', () {
      expect(() => ApiClient.parseEnvelope(status: 200, body: '{"success":false,"error":{"message":"No"}}'), throwsA(isA<ApiError>()));
    });

    test('auth endpoints', () {
      expect(ApiClient.isAuthEndpoint('/auth/refresh'), isTrue);
      expect(ApiClient.isAuthEndpoint('/auth?x=1'), isTrue);
      expect(ApiClient.isAuthEndpoint('/authors'), isFalse);
    });
  });

  test('token claims', () {
    final exp = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;
    final claims = JwtClaims.tryParse(_jwt({'sub': 'u1', 'role': 'VENDOR', 'exp': exp}))!;
    expect(claims.role, Role.vendor);
    expect(claims.subject, 'u1');
    expect(claims.expiresWithin(const Duration(seconds: 10)), isFalse);
    expect(JwtClaims.tryParse('nonsense'), isNull);
  });

  test('money and refs', () {
    expect(formatMoney(2), '₹2');
    expect(formatMoney(2.5), '₹2.50');
    expect(formatMoney(1340), '₹1,340');
    expect(orderRef('01a288e4-a54c-7688-9c1c-7c321ee9579f'), '#E9579F');
    expect(clockTime('08:00:00'), '8:00\u202Fam');
    expect(clockTime('22:30:00'), '10:30\u202Fpm');
  });

  test('checkout payload matches the API contract', () {
    final state = CheckoutState(
      serviceType: 'NORMAL_PRINT',
      files: [
        DraftFile(
          key: 'k1',
          kind: DraftFileKind.document,
          name: 'a.pdf',
          mimeType: 'application/pdf',
          localPath: '/tmp/a.pdf',
          status: UploadStatus.uploaded,
          uploaded: const UploadedInfo(fileId: 'f1', fileType: 'pdf', mimeType: 'application/pdf', originalName: 'a.pdf', size: 10, pageCount: 3, previewUrl: ''),
          settings: const PrintSettings(pageSize: 'A4', color: 'bw', copies: 2, pageSelection: '1-2', sides: 'double', paperType: 'normal_paper'),
        ),
        DraftFile(
          key: 'k2',
          kind: DraftFileKind.image,
          name: 'p.jpg',
          mimeType: 'image/jpeg',
          localPath: '/tmp/p.jpg',
          status: UploadStatus.uploaded,
          uploaded: const UploadedInfo(fileId: 'f2', fileType: 'image', mimeType: 'image/jpeg', originalName: 'p.jpg', size: 10, pageCount: 1, previewUrl: ''),
          settings: const PrintSettings(photoSize: 'passport_photo', photoFinish: 'glossy', copies: 1),
        ),
      ],
      stationery: const {'s1': 2},
      couponCode: 'WELCOME50',
    );
    expect(withCoupon(state.payload(), state.couponCode), {
      'service_type': 'NORMAL_PRINT',
      'files': [
        {
          'file_id': 'f1',
          'type': 'document',
          'settings': {'page_size': 'A4', 'color': 'bw', 'copies': 2, 'page_selection': '1-2', 'sides': 'double', 'paper_type': 'normal_paper'},
        },
        {'file_id': 'f2', 'type': 'image', 'settings': {'copies': 1, 'photo_size': 'passport_photo', 'photo_finish': 'glossy'}},
      ],
      'stationery_items': [
        {'item_id': 's1', 'quantity': 2},
      ],
      'coupon_code': 'WELCOME50',
    });
  });
}
