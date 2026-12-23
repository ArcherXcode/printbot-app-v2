import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/offline/network_status.dart';
import '../../core/offline/offline_store.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/chat/chat_api.dart';
import '../../features/chat/chat_availability.dart';
import '../../features/chat/chat_connection.dart';
import '../../features/chat/chat_labels.dart';
import '../../features/chat/chat_models.dart';
import '../../features/chat/chat_session.dart';
import '../../features/offline/offline.dart';
import '../../ui/ui.dart';
import 'chat/chat_widgets.dart';
import 'support/tickets.dart' show supportEmail;

/// Builds the screen's live connection (tests give fake sockets).
final chatConnectionFactoryProvider = Provider<ChatConnection Function(ChatConnectionListener listener, ChatConfig Function() config)>((ref) {
  final client = ref.watch(apiClientProvider);
  final api = ref.watch(chatApiProvider);
  return (listener, config) => ChatConnection(
        listener: listener,
        http: api,
        uri: () => chatSocketUri(config()),
        token: () async {
          await client.ensureFreshAccessToken();
          return ref.read(sessionProvider).accessToken;
        },
        refresh: client.refreshSession,
      );
});

/// Chat with PrintBot support (nestPrintbotBackend docs/live-chat.md, "The contract for the Flutter app"; the web app's
/// ChatPanel), for customers and shop owners: the active conversation live, or the start form during office hours and
/// the away form outside them, earlier chats read-only, and a block. A chat starts from a support request that is still
/// unsolved after an hour ([ticketId], from its page); without one the screen only shows the chats there are. Opened
/// from a support request, from Help while a chat is active, and by `support.chat` notifications.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, this.ticketId});

  /// The support request a new chat is about.
  final String? ticketId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final ChatSession _session;
  late final AppLifecycleListener _lifecycle;
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  String? _composerError, _topic;
  bool _starting = false;

  /// The request a new chat is about: the one this screen was opened from, or the chat that just ended.
  late String? _ticketId = widget.ticketId;

  /// A live start was refused because office hours just ended: the away form, with the message kept.
  String? _closedDraft;
  int? _announced;

  @override
  void initState() {
    super.initState();
    final availability = ref.read(chatAvailabilityProvider);
    final connect = ref.read(chatConnectionFactoryProvider);
    _session = ChatSession(
      api: ref.read(chatApiProvider),
      config: availability.config ?? const ChatConfig(enabled: true),
      connect: (listener) => connect(listener, () => _session.config),
      // The active chat's latest messages stay readable offline (docs/offline.md).
      cache: StoredChatHistory(ref.read(offlineStoreProvider)),
    );
    _session.addListener(_onSession);
    _scroll.addListener(_onScroll);
    _lifecycle = AppLifecycleListener(
      onPause: _session.appPaused,
      onResume: () {
        _session.appResumed();
        unawaited(ref.read(chatAvailabilityProvider.notifier).check());
        _updateVisible();
      },
    );
    if (availability.available && canChat(ref.read(sessionProvider).role)) _session.start();
    // Office hours as they are now (open, or the away form).
    unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _session.removeListener(_onSession);
    _session.dispose();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    // A screen reader hears PrintBot's new messages as they come (once each).
    final incoming = _session.lastIncoming;
    if (incoming != null && incoming.seq != _announced && _session.visible) {
      _announced = incoming.seq;
      final who = incoming.authorName ?? 'PrintBot support';
      unawaited(SemanticsService.sendAnnouncement(View.of(context), incoming.isEvent ? incoming.body : '$who: ${incoming.body}', Directionality.of(context)));
    }
    setState(() {});
  }

  /// Scrolled to the top (the end of the reversed list): the older page.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 80 && _session.hasOlder && !_session.olderLoading) unawaited(_session.loadOlder());
  }

  void _updateVisible() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _session.visible = mounted && (ModalRoute.of(context)?.isCurrent ?? true) && (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  void _toBottom() {
    if (_scroll.hasClients && _scroll.position.pixels > 0) {
      _scroll.animateTo(0, duration: Motion.of(context, const Duration(milliseconds: 250)), curve: Motion.ease);
    }
  }

  // ---- actions ----

  void _send() {
    final problem = messageProblem(_draft.text, _session.config);
    if (problem != null) {
      setState(() => _composerError = problem);
      return;
    }
    setState(() => _composerError = null);
    _session.send(_draft.text);
    _draft.clear();
    _toBottom();
  }

  Future<void> _start() async {
    final problem = messageProblem(_draft.text, _session.config);
    if (problem != null) {
      setState(() => _composerError = problem);
      return;
    }
    setState(() {
      _composerError = null;
      _starting = true;
    });
    try {
      await _session.startChat(message: _draft.text.trim(), ticketId: _ticketId, topic: _topic);
      Haptics.success();
      _draft.clear();
      _topic = null;
    } catch (error) {
      if (!mounted) return;
      final code = chatErrorCode(error);
      if (code == 'CHAT_CLOSED') {
        // Office hours just ended: leave a message instead, with what was written.
        setState(() => _closedDraft = _draft.text);
        unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
      } else {
        if (code == 'CHAT_BLOCKED') unawaited(_session.loadOverview());
        setState(() => _composerError = asApiError(error).message);
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _end() async {
    if (refuseOffline(ref.read(networkStatusProvider), 'Ending the chat')) return;
    final ok = await confirmAction(
      context,
      title: 'End this chat?',
      message: 'You can chat again from your support request while it isn’t solved. Support can still see this conversation.',
      confirmLabel: 'Yes, end chat',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      // The thread says so ("You ended the chat.") and the footer offers a new one.
      await _session.end();
      Haptics.success();
    } catch (error) {
      Toasts.error("Couldn't end the chat", description: asApiError(error).message);
    }
  }

  void _startNew() {
    _ticketId = _session.current?.ticketId ?? _ticketId;
    _session.startNew();
    _draft.clear();
    setState(() {
      _composerError = null;
      _closedDraft = null;
      _topic = null;
    });
    unawaited(ref.read(chatAvailabilityProvider.notifier).check(force: true));
  }

  /// From a past chat back to the start: the active chat if there is one.
  void _back() {
    _session.startNew();
    _session.mode = ChatMode.auto;
    final active = _session.overview?.active;
    if (active != null && !active.resolved) _session.adopt(active);
  }

  Future<void> _sendOffline({required String topic, required String message}) async {
    await _session.sendOffline(message: message, ticketId: _ticketId, topic: topic);
    Haptics.success();
    _draft.clear();
    if (mounted) setState(() => _closedDraft = null);
  }

  // ---- building ----

  @override
  Widget build(BuildContext context) {
    final availability = ref.watch(chatAvailabilityProvider);
    final role = ref.watch(sessionProvider.select((session) => session.role));
    ref.listen(chatAvailabilityProvider, (previous, next) {
      final config = next.config;
      if (config == null) return;
      _session.config = config;
      if (canChat(ref.read(sessionProvider).role)) _session.start();
    });
    _updateVisible();
    final session = _session;
    final config = session.config;
    final current = session.current;
    final live = supportAvailability(config);

    // No chat here (the route group is off, it's switched off, or this account can't chat): say so, nothing else.
    if (!canChat(role) || (availability.checkedAt != null && !availability.available && current == null)) {
      return PbScreen(title: 'PrintBot support', children: [
        Padding(
          padding: context.gutter,
          child: EmptyState(
            icon: LucideIcons.message_circle_off,
            tone: TileTone.neutral,
            title: "Chat isn't available right now.",
            message: 'You can still open a support request or email $supportEmail.',
            actionLabel: 'Go to Help and support',
            onAction: () => context.canPop() ? context.pop() : context.go('/support'),
          ),
        ),
      ]);
    }

    final subtitle = current != null && current.assignedName != null && !current.resolved ? '${current.assignedName} is helping you' : live.line;
    final tone = current != null && current.assignedName != null && !current.resolved
        ? TileTone.success
        : (config.openNow ? (config.staffOnline ? TileTone.success : TileTone.warning) : TileTone.neutral);
    final showEnd = current != null && !current.resolved && current.canReply && session.mode != ChatMode.history && session.blocked == null;

    Widget body;
    Widget? footer;
    if (session.status == ChatLinkStatus.stopped && session.overview == null && session.overviewError == null) {
      body = _centered(const EmptyState(icon: LucideIcons.message_circle_off, tone: TileTone.neutral, title: "Chat isn't available for this account."));
    } else if (current == null && session.overview == null && session.overviewError == null) {
      body = const _Loading();
    } else if (current == null && session.overview == null) {
      body = _centered(EmptyState(
        tone: TileTone.danger,
        title: "Couldn't open the chat.",
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: session.loadOverview,
      ));
    } else if (current != null) {
      final resolved = current.resolved;
      final network = ref.watch(networkStatusProvider);
      final savedAt = session.savedCopyAt;
      // Offline with the saved copy: when it was saved, and that messages written now go once the connection is back.
      final showSaved = savedAt != null && network.offline && !resolved;
      body = Column(children: [
        if (showSaved)
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: OfflineBanner(headline: offlineHeadline(network, savedAt), note: "Messages you write are sent when you're back online."),
          )
        else if (!resolved && session.status == ChatLinkStatus.reconnecting)
          const ConnectionBanner(),
        Expanded(
          child: session.loadingConversation && session.messages.isEmpty
              ? const _Loading()
              : session.loadError
                  ? _centered(EmptyState(
                      tone: TileTone.danger,
                      title: "Couldn't load this chat.",
                      message: 'Check your connection and try again.',
                      actionLabel: 'Try again',
                      onAction: session.reload,
                    ))
                  : _thread(session, current),
        ),
      ]);
      if (resolved) {
        final history = session.mode == ChatMode.history;
        final ended = history ? 'This chat ended ${formatDateTimeOf(current.resolvedAt ?? current.lastMessageAt) ?? ''}.'.replaceAll(' .', '.') : 'This chat has ended.';
        final canStart = session.blocked == null && session.activeElsewhere == null && (current.ticketId ?? _ticketId) != null;
        footer = BottomBar(
          hint: '$ended${current.ticketId != null ? ' You can keep writing in your support request.' : ''}',
          children: [
            if (history) PbButton(size: ButtonSize.lg, variant: ButtonVariant.secondary, label: 'Back', onPressed: _back, fullWidth: true),
            if (canStart) PbButton(size: ButtonSize.lg, label: 'Chat again', onPressed: _startNew, fullWidth: true),
          ],
        );
      } else if (session.blocked == null) {
        // Blocked: the notice above the messages says why, and there is no composer (contract 2).
        footer = ChatComposer(
          controller: _draft,
          onSend: _send,
          onChanged: (text) {
            if (_composerError != null) setState(() => _composerError = null);
            if (text.trim().isNotEmpty) session.typing();
          },
          enabled: session.canReply,
          maxLength: config.maxLength,
          maxLines: config.maxLines,
          error: _composerError,
        );
      }
    } else if (session.blocked != null) {
      body = ListView(padding: const EdgeInsets.fromLTRB(0, 16, 0, 32), children: spaced([
        Padding(padding: context.gutter, child: BlockedNotice(block: session.blocked!)),
        _earlier(session),
      ], 24));
    } else if (_ticketId == null) {
      body = ListView(padding: const EdgeInsets.fromLTRB(0, 16, 0, 32), children: spaced([
        Padding(
          padding: context.gutter,
          child: EmptyState(
            icon: LucideIcons.messages_square,
            title: 'Chat starts from a support request.',
            message: "Tell us what's wrong first. If it isn't solved within an hour, you can chat with us from your request.",
            actionLabel: 'Go to Help and support',
            onAction: () => context.canPop() ? context.pop() : context.go('/support'),
          ),
        ),
        _earlier(session),
      ], 24));
    } else if (_closedDraft != null || !config.openNow) {
      body = _OfflineForm(
        key: const ValueKey('offline'),
        config: config,
        shop: role == Role.vendor,
        initialMessage: _closedDraft ?? _draft.text,
        onSubmit: _sendOffline,
        onBlocked: session.loadOverview,
        earlier: _earlier(session),
      );
    } else {
      final name = ref.watch(sessionProvider.select((s) => s.firstName));
      final shop = role == Role.vendor;
      body = ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 32),
        children: spaced([
          Padding(
            padding: context.gutter,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const IconTile(LucideIcons.messages_square, tone: TileTone.brand, size: 44, iconSize: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Semantics(header: true, child: PbText('Hi ${name.isEmpty ? 'there' : name}, how can we help?', variant: TextVariant.headline)),
                  const SizedBox(height: 4),
                  PbText(
                    '${shop ? 'Ask about orders, payouts, printing or your shop.' : 'Ask about an order, a payment or your account.'} We reply right here.',
                    variant: TextVariant.subhead,
                    tone: TextTone.textSecondary,
                  ),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: context.gutter,
            child: TopicChips(
              label: "What's it about? (optional)",
              topics: config.topicsFor(shop: shop),
              value: _topic,
              onChanged: (value) => setState(() => _topic = value),
            ),
          ),
          _earlier(session),
        ], 24),
      );
      footer = ChatComposer(
        controller: _draft,
        onSend: _start,
        onChanged: (_) {
          if (_composerError != null) setState(() => _composerError = null);
        },
        busy: _starting,
        maxLength: config.maxLength,
        maxLines: config.maxLines,
        placeholder: 'Write your question',
        sendLabel: 'Start chat',
        error: _composerError,
      );
    }

    return PbScreen(
      titleWidget: NavTitle(title: 'PrintBot support', subtitle: subtitle, tone: tone),
      title: 'PrintBot support',
      navActions: [
        if (showEnd) Padding(padding: const EdgeInsets.only(right: 4), child: PbButton(label: 'End chat', variant: ButtonVariant.plain, size: ButtonSize.sm, onPressed: _end)),
      ],
      scroll: false,
      gap: 0,
      footer: footer,
      children: [Expanded(child: SmoothSwitcher(child: KeyedSubtree(key: ValueKey(_bodyKey(session)), child: body)))],
    );
  }

  /// What the body shows, so switching between them cross-fades (and only then).
  String _bodyKey(ChatSession session) {
    final current = session.current;
    if (current != null) return 'conversation:${current.id}';
    if (session.blocked != null) return 'blocked';
    if (_ticketId == null) return session.overview == null ? 'loading' : 'none';
    if (_closedDraft != null || !session.config.openNow) return 'offline';
    return session.overview == null ? 'loading' : 'start';
  }

  Widget _centered(Widget child) => ListView(padding: EdgeInsets.fromLTRB(context.spacing.gutter, 24, context.spacing.gutter, 24), children: [child]);

  Widget _earlier(ChatSession session) {
    final items = (session.overview?.past ?? const <ChatConversation>[]).where((item) => item.id != session.current?.id).toList();
    return EarlierChats(items: items, config: session.config, onOpen: session.openPast);
  }

  /// The conversation, newest at the bottom (a reversed list: it starts at the end and stays there as messages come).
  Widget _thread(ChatSession session, ChatConversation conversation) {
    final rows = <Widget>[];
    final messages = session.messages;
    final seen = session.thread.seenSeq(conversation.staffLastReadSeq);
    final now = DateTime.now();
    if (session.hasOlder) {
      rows.add(Center(
        child: session.olderLoading
            ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            : PbButton(label: 'Earlier messages', variant: ButtonVariant.plain, size: ButtonSize.sm, onPressed: () => unawaited(session.loadOlder())),
      ));
    }
    if (session.blocked != null) rows.add(Padding(padding: const EdgeInsets.only(top: 12), child: BlockedNotice(block: session.blocked!)));
    if (session.offlineSent) {
      rows.add(const Padding(
        padding: EdgeInsets.only(top: 12),
        child: PbBanner(tone: BannerTone.success, title: 'Thanks, we got your message', text: "We'll reply here and by email."),
      ));
    }
    var previousDay = '';
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      final day = dayLabel(message.createdAt, now: now);
      if (day != previousDay) {
        rows.add(ChatDaySeparator(day, key: ValueKey('day-$day-${message.seq}')));
        previousDay = day;
      }
      if (message.isEvent) {
        final ticket = message.event == 'ticket' ? message.ticketId : null;
        rows.add(ChatEventLine(
          key: ValueKey(message.id),
          message: message,
          onOpenTicket: ticket == null ? null : () => context.push('/support/ticket/${Uri.encodeComponent(ticket)}'),
        ));
        continue;
      }
      final before = i > 0 ? messages[i - 1] : null;
      final after = i + 1 < messages.length ? messages[i + 1] : null;
      final first = !_sameRun(before, message) || dayLabel(before?.createdAt, now: now) != day;
      final last = !_sameRun(message, after) || dayLabel(after?.createdAt, now: now) != day;
      rows.add(ChatBubble(key: ValueKey(message.id), message: message, first: first, last: last, seen: seen == message.seq));
    }
    for (final item in session.pending) {
      rows.add(PendingBubble(key: ValueKey('pending-${item.clientId}'), item: item, onRetry: () => session.retry(item.clientId), onDiscard: () => session.discard(item.clientId)));
    }
    if (session.typingName != null && !conversation.resolved) rows.add(TypingRow(key: const ValueKey('typing'), name: session.typingName!));
    final reversed = rows.reversed.toList();
    return Semantics(
      label: 'Messages',
      explicitChildNodes: true,
      child: ListView.builder(
        controller: _scroll,
        reverse: true,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(context.spacing.gutter, 8, context.spacing.gutter, 16),
        itemCount: reversed.length,
        // Keeps each row's state (a link's recognizers, the typing dots) as rows move.
        findChildIndexCallback: (key) {
          final index = reversed.indexWhere((row) => row.key == key);
          return index < 0 ? null : index;
        },
        itemBuilder: (context, index) => reversed[index],
      ),
    );
  }

  /// Bubbles from the same side this close together form one run (one name, one time).
  static bool _sameRun(ChatMessage? a, ChatMessage? b) {
    if (a == null || b == null || a.isEvent || b.isEvent) return false;
    if (a.sender != b.sender || (a.sender == 'staff' && a.authorName != b.authorName)) return false;
    final at = parseDate(a.createdAt), bt = parseDate(b.createdAt);
    if (at == null || bt == null) return false;
    return bt.difference(at).abs() < const Duration(minutes: 5);
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(padding: EdgeInsets.only(top: 16), child: SkeletonRows(count: 4, withLeading: true));
}

/// Outside office hours: leave a message; support answers here and by email.
class _OfflineForm extends StatefulWidget {
  const _OfflineForm({
    super.key,
    required this.config,
    required this.shop,
    required this.initialMessage,
    required this.onSubmit,
    required this.onBlocked,
    required this.earlier,
  });

  final ChatConfig config;
  final bool shop;
  final String initialMessage;
  final Future<void> Function({required String topic, required String message}) onSubmit;
  final Future<void> Function() onBlocked;
  final Widget earlier;

  @override
  State<_OfflineForm> createState() => _OfflineFormState();
}

class _OfflineFormState extends State<_OfflineForm> {
  late final _message = TextEditingController(text: widget.initialMessage);
  String? _topic, _topicError, _messageError, _formError;
  bool _busy = false;
  int _shake = 0;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final problem = messageProblem(_message.text, widget.config);
    setState(() {
      _topicError = _topic == null ? "Choose what it's about." : null;
      _messageError = problem;
      _formError = null;
    });
    if (_topic == null || problem != null) {
      setState(() => _shake++);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onSubmit(topic: _topic!, message: _message.text.trim());
    } catch (error) {
      if (chatErrorCode(error) == 'CHAT_BLOCKED') unawaited(widget.onBlocked());
      if (mounted) {
        setState(() {
          _formError = asApiError(error).message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hours = summarizeHours(widget.config.hours);
    final back = widget.config.opensAt != null ? formatOpensAt(widget.config.opensAt!) : null;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Column(children: [
      Expanded(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(0, 16, 0, 32),
          children: spaced([
            Padding(
              padding: context.gutter,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const IconTile(LucideIcons.moon, tone: TileTone.neutral, size: 44, iconSize: 22),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Semantics(
                      header: true,
                      child: PbText(back != null ? "We're away right now. We're back $back." : "We're away right now.", variant: TextVariant.headline),
                    ),
                    const SizedBox(height: 4),
                    PbText(
                      "Leave a message and we'll reply here and by email.${hours != null ? ' Chat hours: $hours.' : ''}",
                      variant: TextVariant.subhead,
                      tone: TextTone.textSecondary,
                    ),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: context.gutter,
              child: TopicChips(
                label: "What's it about?",
                topics: widget.config.topicsFor(shop: widget.shop),
                value: _topic,
                error: _topicError,
                onChanged: (value) => setState(() {
                  _topic = value;
                  _topicError = null;
                }),
              ),
            ),
            Padding(
              padding: context.gutter,
              child: PbTextField(
                label: 'Your message',
                controller: _message,
                placeholder: 'What can we help with?',
                maxLines: 8,
                error: _messageError,
                onChanged: (_) {
                  if (_messageError != null) setState(() => _messageError = null);
                },
              ),
            ),
            if (_formError != null) PbBanner(inset: true, tone: BannerTone.danger, text: _formError!),
            widget.earlier,
          ], 24),
        ),
      ),
      Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: BottomBar(
          insetBottom: keyboard == 0,
          children: [
            Shake(
              trigger: _shake == 0 ? null : _shake,
              child: PbButton(size: ButtonSize.lg, label: 'Leave a message', loading: _busy, onPressed: _submit, fullWidth: true),
            ),
          ],
        ),
      ),
    ]);
  }
}

/// The chat on a support request's page (contract 1), for the person who raised it: from when it can be opened while
/// the request is new, then the way in; or the way back to the chat that is open already.
class TicketChatCard extends ConsumerStatefulWidget {
  const TicketChatCard({super.key, required this.ticketId});
  final String ticketId;

  @override
  ConsumerState<TicketChatCard> createState() => _TicketChatCardState();
}

class _TicketChatCardState extends ConsumerState<TicketChatCard> {
  Timer? _opens;
  String? _opensAt;

  @override
  void dispose() {
    _opens?.cancel();
    super.dispose();
  }

  /// Asks again the moment the chat opens.
  void _watchOpening(ChatTicket? ticket) {
    final at = ticket != null && ticket.waiting ? ticket.availableAt : null;
    if (at == _opensAt) return;
    _opensAt = at;
    _opens?.cancel();
    final opens = parseDate(at);
    if (opens == null) return;
    final left = opens.difference(DateTime.now()) + const Duration(seconds: 1);
    _opens = Timer(left.isNegative ? const Duration(seconds: 1) : left, () {
      _opensAt = null;
      if (mounted) ref.invalidate(ticketChatProvider(widget.ticketId));
    });
  }

  @override
  Widget build(BuildContext context) {
    final ticketId = widget.ticketId;
    final config = ref.watch(chatAvailabilityProvider).config;
    final overview = ref.watch(ticketChatProvider(ticketId)).value;
    final ticket = overview?.ticket;
    _watchOpening(ticket);
    if (config == null || !config.enabled || overview == null || ticket == null || overview.blocked != null) return const SizedBox.shrink();
    final active = overview.active;
    if (active != null) {
      final other = active.ticketId != null && active.ticketId != ticketId;
      if (other && !ticket.canChat) return const SizedBox.shrink();
      return _ChatCard(
        config: config,
        active: active,
        title: other ? 'You have a chat open about another request' : null,
        line: other ? 'End that chat to talk about this one.' : null,
        onPressed: () => context.push('/support/chat'),
      );
    }
    if (ticket.waiting) {
      final opens = parseDate(ticket.availableAt)?.toLocal();
      if (opens == null) return const SizedBox.shrink();
      return PbBanner(inset: true, icon: LucideIcons.clock, text: "We're looking at this. If it isn't solved by ${formatTime(opens)}, you can chat with us here.");
    }
    if (!ticket.canChat) return const SizedBox.shrink();
    return _ChatCard(
      config: config,
      title: 'Still not solved? Chat with us',
      onPressed: () => context.push('/support/chat?ticket=${Uri.encodeQueryComponent(ticketId)}'),
    );
  }
}

/// Help's way back to the chat that is open (nothing without one: a chat starts from a support request).
class ActiveChatCard extends ConsumerWidget {
  const ActiveChatCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(chatAvailabilityProvider).config;
    final active = ref.watch(chatOverviewProvider).value?.active;
    if (config == null || !config.enabled || active == null) return const SizedBox.shrink();
    return _ChatCard(config: config, active: active, onPressed: () => context.push('/support/chat'));
  }
}

class _ChatCard extends StatelessWidget {
  const _ChatCard({required this.config, required this.onPressed, this.active, this.title, this.line});
  final ChatConfig config;
  final ChatConversation? active;
  final String? title, line;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final unread = active?.unread ?? 0;
    final heading = title ?? 'Chat with PrintBot support';
    final text = line ??
        (unread > 0
            ? 'PrintBot replied · ${pluralize(unread, 'new message')}'
            : active != null
                ? 'Your chat is open · pick up where you left off'
                : supportAvailability(config).line);
    final label = active != null ? 'Open chat' : (config.openNow ? 'Chat with us' : 'Leave a message');
    return PbCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          container: true,
          label: '$heading. $text',
          excludeSemantics: true,
          child: Row(children: [
            SupportAvatar(config: config, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(heading, variant: TextVariant.headline),
                const SizedBox(height: 2),
                PbText(text, variant: TextVariant.subhead, tone: unread > 0 ? TextTone.accentText : TextTone.textSecondary),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        PbButton(
          label: unread > 0 ? '$label · $unread new' : label,
          icon: LucideIcons.message_circle,
          size: ButtonSize.lg,
          fullWidth: true,
          semanticLabel: unread > 0 ? '$label, ${pluralize(unread, 'new message')}' : label,
          onPressed: onPressed,
        ),
      ]),
    );
  }
}
