import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../ui/feedback.dart';
import '../auth/jwt.dart';
import '../auth/session.dart';
import '../config.dart';

const _docxMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const maxSharedFiles = 10;

/// A file another app shared to PrintBot (WhatsApp, Mail, Gmail, Files, Photos), waiting for a shop
/// (expoPrintbotApp lib/share/sharedFiles.ts). The share plugin copies it to the app's cache, so [path] is a real file.
class SharedFile {
  const SharedFile({required this.path, required this.name, required this.mimeType, required this.size, required this.isImage});
  final String path, name, mimeType;
  final int? size;
  final bool isImage;
}

({bool image, String mime})? _kindOf(String name, String? mimeType) {
  final lower = name.toLowerCase();
  final mime = (mimeType ?? '').toLowerCase();
  if (mime.startsWith('image/') && mime != 'image/svg+xml') return (image: true, mime: mime);
  if (mime == 'application/pdf' || lower.endsWith('.pdf')) return (image: false, mime: 'application/pdf');
  if (mime == _docxMime || lower.endsWith('.docx')) return (image: false, mime: _docxMime);
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return (image: true, mime: 'image/jpeg');
  if (lower.endsWith('.png')) return (image: true, mime: 'image/png');
  if (lower.endsWith('.webp')) return (image: true, mime: 'image/webp');
  return null;
}

/// Keeps what PrintBot can print (PDF, Word .docx, photos up to 150 MB, at most 10) and says why the rest was left out.
/// [sizeOf] is the file size (null when unknown).
({List<SharedFile> files, List<String> skipped}) classifySharedFiles(List<({String path, String? mimeType})> input, {int? Function(String path)? sizeOf}) {
  final files = <SharedFile>[];
  final skipped = <String>[];
  for (final item in input) {
    final base = item.path.split('/').last;
    final name = base.isEmpty ? 'Shared file' : _decodedName(base);
    final kind = _kindOf(name, item.mimeType);
    if (kind == null) {
      skipped.add('$name: PrintBot prints PDF, Word (.docx) and photos');
      continue;
    }
    final size = sizeOf?.call(item.path);
    if (size != null && size > AppConfig.maxUploadBytes) {
      skipped.add('$name: larger than ${AppConfig.maxUploadMb} MB');
      continue;
    }
    if (files.length >= maxSharedFiles) {
      skipped.add('$name: $maxSharedFiles files at a time');
      continue;
    }
    files.add(SharedFile(path: item.path, name: name, mimeType: kind.mime, size: size, isImage: kind.image));
  }
  return (files: files, skipped: skipped);
}

/// A URL-encoded name is decoded; one that isn't valid encoding ("Notes #1 100%.pdf") is kept as it is.
String _decodedName(String base) {
  try {
    return Uri.decodeComponent(base);
  } on ArgumentError {
    return base;
  }
}

/// The shared items that are files. The share plugin types an item by its MIME type, so a shared .txt file arrives as
/// `text` like shared text does: it counts when a file is behind it (and is then turned down by name, as in Expo).
/// Links and plain text are not files.
@visibleForTesting
List<({String path, String? mimeType})> sharedFileItems(List<SharedMediaFile> media, {bool Function(String path)? isFile}) {
  final exists = isFile ?? _isFile;
  return [
    for (final m in media)
      if (m.type != SharedMediaType.url && (m.type != SharedMediaType.text || exists(m.path))) (path: m.path, mimeType: m.mimeType),
  ];
}

bool _isFile(String path) {
  try {
    return File(path).existsSync();
  } catch (_) {
    return false;
  }
}

class SharedFilesState {
  const SharedFilesState({this.files = const [], this.skipped = const [], this.shown = false, this.handedOff = false});
  final List<SharedFile> files;
  final List<String> skipped;

  /// The "Print shared files" screen has been opened for this batch.
  final bool shown;

  /// The customer chose where to print them: the next Files step adds them to the order and clears them.
  final bool handedOff;

  SharedFilesState copyWith({List<SharedFile>? files, bool? shown, bool? handedOff}) =>
      SharedFilesState(files: files ?? this.files, skipped: skipped, shown: shown ?? this.shown, handedOff: handedOff ?? this.handedOff);

  bool get pending => files.isNotEmpty || skipped.isNotEmpty;
}

/// Files shared to the app, waiting for the share screen (expoPrintbotApp lib/store/shared-files-store.ts).
class SharedFilesController extends Notifier<SharedFilesState> {
  @override
  SharedFilesState build() => const SharedFilesState();

  /// A new batch replaces the old one (not shown, not handed off yet).
  void receive(List<SharedFile> files, List<String> skipped) => state = SharedFilesState(files: files, skipped: skipped);
  void markShown() => state = state.copyWith(shown: true);
  void remove(String path) => state = state.copyWith(files: state.files.where((f) => f.path != path).toList());

  /// The customer picked a shop and service for them (expoPrintbotApp sharedFiles `handOff`).
  void handOff() => state = state.copyWith(handedOff: true);

  /// The files went into an order, or the customer dismissed them.
  void clear() => state = const SharedFilesState();
}

final sharedFilesProvider = NotifierProvider<SharedFilesController, SharedFilesState>(SharedFilesController.new);

/// Android's MainActivity counts shared files the app isn't allowed to read and leaves them out of the share, then
/// calls `unreadable`; the app takes the count with `takeUnreadable` (also once at start, for a cold-start share).
@visibleForTesting
const unreadableSharesChannel = MethodChannel('cloud.printbot.app/share');

/// Takes what another app shared to PrintBot (an Android share intent), keeps the printable files and opens
/// "Print shared files" (/share) once a customer is signed in (expoPrintbotApp components/share/ShareIntentBridge.tsx).
/// Signed out, the files wait for sign-in; shops and admins are told sharing is for customer accounts.
class ShareIntentBridge extends ConsumerStatefulWidget {
  const ShareIntentBridge({super.key, required this.router, required this.child, this.listen});
  final GoRouter router;
  final Widget child;

  /// Whether to take shares: on Android and iOS unless a test says otherwise.
  final bool? listen;

  @override
  ConsumerState<ShareIntentBridge> createState() => _ShareIntentBridgeState();
}

class _ShareIntentBridgeState extends ConsumerState<ShareIntentBridge> {
  StreamSubscription<List<SharedMediaFile>>? _subscription;
  bool _askedToSignIn = false;

  @override
  void initState() {
    super.initState();
    if (!(widget.listen ?? (Platform.isAndroid || Platform.isIOS))) return;
    _subscription = ReceiveSharingIntent.instance.getMediaStream().listen(_receive, onError: (_) => _failed());
    ReceiveSharingIntent.instance.getInitialMedia().then((media) {
      _receive(media);
      ReceiveSharingIntent.instance.reset();
    }, onError: (_) => _failed());
    unreadableSharesChannel.setMethodCallHandler((call) async {
      if (call.method == 'unreadable') await _takeUnreadable();
    });
    _takeUnreadable();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    unreadableSharesChannel.setMethodCallHandler(null);
    super.dispose();
  }

  void _failed() => Toasts.error("Couldn't open what you shared", description: 'Try sharing it again, or add it from inside PrintBot.');

  /// Files the app wasn't allowed to read (Android's MainActivity keeps them from the share plugin, which would crash).
  Future<void> _takeUnreadable() async {
    final int files;
    try {
      files = await unreadableSharesChannel.invokeMethod<int>('takeUnreadable') ?? 0;
    } on MissingPluginException {
      return; // iOS: its share extension hands over copies the app can read.
    } on PlatformException {
      return;
    }
    if (files <= 0 || !mounted) return;
    Toasts.error(
      files == 1 ? "Couldn't open that file" : "Couldn't open $files files",
      description: files == 1 ? 'Try sharing it again, or add it from inside PrintBot.' : 'Try sharing them again, or add them from inside PrintBot.',
    );
  }

  void _receive(List<SharedMediaFile> media) {
    if (media.isEmpty) return;
    final fileItems = sharedFileItems(media);
    final result = classifySharedFiles(fileItems, sizeOf: (path) {
      try {
        return File(path).lengthSync();
      } catch (_) {
        return null;
      }
    });
    _askedToSignIn = false;
    if (result.files.isEmpty && result.skipped.isEmpty) {
      // A link or text, not a file.
      Toasts.info('Share the file itself', description: 'PrintBot prints PDFs, Word documents and photos.');
      return;
    }
    ref.read(sharedFilesProvider.notifier).receive(result.files, result.skipped);
    _maybeOpen();
  }

  /// Opens the share screen when a customer is in the app.
  void _maybeOpen() {
    final shared = ref.read(sharedFilesProvider);
    if (!shared.pending || shared.shown) return;
    final session = ref.read(sessionProvider);
    if (session.status != SessionStatus.signedIn) {
      if (!_askedToSignIn && session.status == SessionStatus.signedOut) {
        _askedToSignIn = true;
        Toasts.info('Sign in to print what you shared');
      }
      return;
    }
    if (session.role != Role.user) {
      ref.read(sharedFilesProvider.notifier).clear();
      Toasts.info('Sharing to print is for customer accounts');
      return;
    }
    ref.read(sharedFilesProvider.notifier).markShown();
    widget.router.push('/share');
  }

  @override
  Widget build(BuildContext context) {
    // A batch that arrived signed out opens once the customer signs in.
    ref.listen(sessionProvider.select((s) => s.status), (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _maybeOpen()));
    return widget.child;
  }
}
