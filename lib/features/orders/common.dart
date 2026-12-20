import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../ui/ui.dart';

/// Shared by the orders, account, notifications, support and payments screens.

/// The Expo query client's default retry (lib/query/query-client.ts): never for a 4xx answer, once for anything else
/// (a dropped connection, a 5xx), a second later. Riverpod would otherwise retry ten times before showing the error.
Duration? queryRetry(int retryCount, Object error) {
  if (error is! ApiError) return null;
  final status = error.status ?? 0;
  if (status >= 400 && status < 500) return null;
  return retryCount < 1 ? const Duration(seconds: 1) : null;
}

/// The lists' retry (orders, support): not for 403/404 (the account can't have them), up to twice otherwise.
Duration? listRetry(int retryCount, Object error) {
  if (error is! ApiError) return null;
  if (error.status == 403 || error.status == 404) return null;
  return retryCount < 2 ? Duration(seconds: 1 << retryCount) : null;
}

/// The Expo query client's global error toast for a failed action (lib/query/query-client.ts `notifyError`): the
/// error's short title and its message. 401s are left to the sign-in screen, cancelled requests say nothing.
void toastApiError(Object error) {
  final mapped = asApiError(error);
  if (mapped.code == 'HTTP_401' || mapped.code == 'ABORTED') return;
  Toasts.error(mapped.title, description: mapped.message);
}

/// `isAccessLimitedError`: the API doesn't offer this to the account (403/404).
bool isAccessLimited(Object? error) => error is ApiError && (error.code == 'HTTP_403' || error.code == 'HTTP_404');

/// TanStack's `refetchInterval` only runs while the screen is focused and the app is in front
/// (`refetchIntervalInBackground: false`): false when the app is in the background, the screen's tab is hidden or
/// another screen covers it.
bool screenIsLive(BuildContext context) {
  final lifecycle = WidgetsBinding.instance.lifecycleState;
  if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return false;
  if (!TickerMode.valuesOf(context).enabled) return false;
  return ModalRoute.of(context)?.isCurrent ?? true;
}

/// The Expo query client's `refetchOnWindowFocus: "always"` for orders, notifications and support conversations:
/// they change while the app is in the background, so they load again when it comes back to the front.
mixin ReloadOnResume<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  AppLifecycleListener? _lifecycle;

  /// Invalidates what this screen shows.
  void reloadOnResume();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (mounted) reloadOnResume();
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }
}
