import '../../core/theme/app_theme.dart';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart' show httpAdapterProvider;
import '../../core/preferences.dart';
import '../../ui/ui.dart';
import 'methods_api.dart';

/// DEBUG BUILDS ONLY. Called from [requestGoogleIdToken] behind `kDebugMode`, so profile and release builds don't
/// contain it. It stands in for Google when the API's Google issuer is the backend's local mock
/// (nestPrintbotBackend tests/flow/google-mock.mjs, the same stand-in the web app's development build uses): the
/// developer picks a test Google account id, the mock signs an ID token for it with this server's nonce. Nothing
/// contacts Google, and the mock's token carries no profile the app could use anyway.

const _lastAccountKey = 'printbot.dev_google_account';

/// The token for the account picked, or null when the sheet is closed.
Future<String?> showDevGoogleMock(BuildContext context, WidgetRef ref, {required String issuer, required String clientId}) => showPbSheet<String>(
      context,
      title: 'Choose a test Google account',
      builder: (_) => _DevGoogleMock(issuer: issuer, clientId: clientId),
    );

class _DevGoogleMock extends ConsumerStatefulWidget {
  const _DevGoogleMock({required this.issuer, required this.clientId});
  final String issuer, clientId;

  @override
  ConsumerState<_DevGoogleMock> createState() => _DevGoogleMockState();
}

class _DevGoogleMockState extends ConsumerState<_DevGoogleMock> {
  late final _account = TextEditingController(text: ref.read(preferencesProvider).getString(_lastAccountKey) ?? 'dev-google-1');
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _account.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final sub = _account.text.trim();
    if (!RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(sub)) {
      setState(() => _error = 'Use letters, numbers, dots, dashes or underscores.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final nonce = await ref.read(methodsApiProvider).googleNonce();
      final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 10), validateStatus: (_) => true, responseType: ResponseType.plain));
      final adapter = ref.read(httpAdapterProvider);
      if (adapter != null) dio.httpClientAdapter = adapter;
      final response = await dio.post<String>('${widget.issuer}/token',
          data: jsonEncode({'sub': sub, 'aud': widget.clientId, 'nonce': nonce}), options: Options(contentType: 'application/json'));
      final body = asJson(response.data == null ? null : jsonDecode(response.data!));
      final token = asString(body['id_token']);
      if (token == null) throw ApiError(code: 'UNKNOWN', message: asString(body['error']) ?? 'The mock issuer refused.');
      await ref.read(preferencesProvider).setString(_lastAccountKey, sub);
      if (mounted) Navigator.of(context).pop(token);
    } on DioException {
      if (mounted) setState(() => _error = "Can't reach the mock issuer at ${widget.issuer}. Is it running, and is its port forwarded to the phone?");
    } on ApiError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = _account.text.trim();
    return Padding(
      padding: context.gutter,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        PbBanner(
          tone: BannerTone.warning,
          icon: LucideIcons.flask_conical,
          title: 'Development build',
          text: 'Tokens come from ${widget.issuer}. Use the same id again to sign in to the account it made. Release builds use Google.',
        ),
        PbTextField(
          label: 'Google account id',
          controller: _account,
          autofocus: true,
          // An id, not words: no suggestions or autocorrect.
          keyboardType: TextInputType.visiblePassword,
          error: _error,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => _continue(),
        ),
        PbButton(label: 'Continue as ${sub.isEmpty ? '…' : sub}', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _continue),
      ], 16)),
    );
  }
}
