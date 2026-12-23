import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/chat/chat_labels.dart';
import '../../../features/chat/chat_models.dart';
import '../../../features/chat/chat_thread.dart';
import '../../../ui/ui.dart';
import '../support/tickets.dart' show supportEmail;

/// The pieces of the chat screen and the Help screen's entry (the web app's src/modules/chat/components): plain-text
/// bubbles with tappable https links, event lines, day separators, unsent bubbles, "is typing", the composer and the
/// forms' parts. Light and dark from the palette, text that grows to 200 %, 48 dp targets, and a label for every message
/// a screen reader reads whole.

/// Opens an https link from a message in the browser.
Future<void> openChatLink(String href) async {
  final uri = Uri.tryParse(href);
  if (uri == null || uri.scheme != 'https') return;
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    Toasts.error("Couldn't open the link");
  }
}

/// [text] as a sentence for a screen reader's label: a full stop unless it already ends with one (or ? or !).
String sentence(String text) {
  final trimmed = text.trim();
  return RegExp(r'[.!?…]$').hasMatch(trimmed) ? trimmed : '$trimmed.';
}

/// "printbot.cloud/help/x" for a link's action label (screen readers): the address without the scheme.
String _linkName(String href) => href.replaceFirst(RegExp('^https://'), '');

/// A message as plain text: line breaks kept, long words wrapped, https:// links underlined and tappable. Never HTML or
/// Markdown (messages come from people; nothing in them is interpreted). Screen readers get the text from the bubble's
/// label and the links as its actions.
class ChatText extends StatefulWidget {
  const ChatText(this.text, {super.key, required this.color, required this.linkColor, this.variant = TextVariant.body});
  final String text;
  final Color color, linkColor;
  final TextVariant variant;

  @override
  State<ChatText> createState() => _ChatTextState();
}

class _ChatTextState extends State<ChatText> {
  late List<ChatTextPart> _parts;
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _split();
  }

  @override
  void didUpdateWidget(ChatText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _split();
  }

  void _split() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _parts = splitLinks(widget.text);
    for (final part in _parts) {
      if (part.href != null) _recognizers.add(TapGestureRecognizer()..onTap = () => openChatLink(part.href!));
    }
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = PbText.styleOf(context, widget.variant, color: widget.color);
    var link = 0;
    return Text.rich(
      TextSpan(children: [
        for (final part in _parts)
          part.href == null
              ? TextSpan(text: part.text)
              : TextSpan(
                  text: part.text,
                  style: TextStyle(color: widget.linkColor, decoration: TextDecoration.underline, decorationColor: widget.linkColor),
                  recognizer: _recognizers[link++],
                ),
      ]),
      style: style,
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
    );
  }
}

/// Screen readers' actions for the links in a message ("Open link printbot.cloud/…").
Map<CustomSemanticsAction, VoidCallback> linkActions(String text) => {
      for (final href in linksIn(text)) CustomSemanticsAction(label: 'Open link ${_linkName(href)}'): () => openChatLink(href),
    };

/// The widest a bubble gets: 85 % of the column, at most 520 dp on tablets.
double bubbleMaxWidth(BoxConstraints constraints) => math.min(constraints.maxWidth * 0.85, 520);

/// One message from the customer (right, accent) or PrintBot (left, raised surface). [first]/[last]: where it sits in
/// a run of messages from the same side (the name above the first, the time below the last).
class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.message, required this.first, required this.last, required this.seen});
  final ChatMessage message;
  final bool first, last, seen;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final mine = message.sender == 'user';
    final time = formatTime(message.createdAt) ?? '';
    final who = mine ? 'You' : (message.authorName != null ? '${message.authorName} from PrintBot support' : 'PrintBot support');
    final label = '$who: ${sentence(message.body)} $time${mine && seen ? '. Seen' : ''}';
    final radius = context.radii.card;
    return Semantics(
      container: true,
      label: label,
      customSemanticsActions: linkActions(message.body),
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.only(top: first ? 10 : 2),
          child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
            if (!mine && first)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: PbText(staffLabel(message.authorName), variant: TextVariant.captionStrong, tone: TextTone.textSecondary),
              ),
            LayoutBuilder(
              builder: (context, constraints) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: bubbleMaxWidth(constraints)),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: mine ? p.accent : p.surface,
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(radius),
                      topRight: Radius.circular(radius),
                      bottomLeft: Radius.circular(!mine && last ? 6 : radius),
                      bottomRight: Radius.circular(mine && last ? 6 : radius),
                    ),
                    boxShadow: mine ? null : Depth.raisedShadow(context),
                    border: mine ? null : Depth.raisedBorder(context),
                  ),
                  child: ChatText(message.body, color: mine ? p.onAccent : p.text, linkColor: mine ? p.onAccent : p.link),
                ),
              ),
            ),
            if (last || (mine && seen))
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                child: PbText(
                  [if (last) time, if (mine && seen) 'Seen'].where((part) => part.isNotEmpty).join(' · '),
                  variant: TextVariant.caption,
                  tone: TextTone.textTertiary,
                  tabular: true,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// A line about the chat itself (someone joined, it ended, it became a support request): centred and small, with a
/// way to the request.
class ChatEventLine extends StatelessWidget {
  const ChatEventLine({super.key, required this.message, this.onOpenTicket});
  final ChatMessage message;
  final VoidCallback? onOpenTicket;

  @override
  Widget build(BuildContext context) {
    final time = formatTime(message.createdAt);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Column(children: [
        Semantics(
          container: true,
          label: '${sentence(message.body)}${time != null ? ' $time' : ''}',
          customSemanticsActions: linkActions(message.body),
          child: ExcludeSemantics(
            child: Column(children: [
              ChatText(message.body, color: context.pb.textTertiary, linkColor: context.pb.link, variant: TextVariant.footnote),
              if (time != null) PbText(time, variant: TextVariant.caption, tone: TextTone.textTertiary, tabular: true),
            ]),
          ),
        ),
        if (onOpenTicket != null) PbButton(label: 'View request', variant: ButtonVariant.plain, size: ButtonSize.sm, onPressed: onOpenTicket),
      ]),
    );
  }
}

/// "Today", "Yesterday", "24 Dec 2026" between the days of a thread.
class ChatDaySeparator extends StatelessWidget {
  const ChatDaySeparator(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Container(height: 1, color: context.pb.border));
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Semantics(
        header: true,
        child: Row(children: [
          line,
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: PbText(label, variant: TextVariant.captionStrong, tone: TextTone.textTertiary)),
          line,
        ]),
      ),
    );
  }
}

/// A message this phone sent that the server hasn't confirmed: "Sending…", or "Not sent" with Retry and Delete.
class PendingBubble extends StatelessWidget {
  const PendingBubble({super.key, required this.item, required this.onRetry, required this.onDiscard});
  final PendingMessage item;
  final VoidCallback onRetry, onDiscard;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final radius = context.radii.card;
    final reason = item.failed ? (item.error != null ? 'Not sent: ${item.error}' : 'Not sent') : 'Sending…';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Semantics(
          container: true,
          label: 'You: ${sentence(item.body)} ${item.failed ? reason : 'Sending'}',
          liveRegion: item.failed,
          child: ExcludeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              LayoutBuilder(
                builder: (context, constraints) => ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: bubbleMaxWidth(constraints)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    // Sending: your own bubble (the line under it says so). Not sent: a danger tint and outline.
                    decoration: BoxDecoration(
                      color: item.failed ? p.dangerSubtle : p.accent,
                      border: item.failed ? Border.all(color: p.danger) : null,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(radius),
                        topRight: Radius.circular(radius),
                        bottomLeft: Radius.circular(radius),
                        bottomRight: const Radius.circular(6),
                      ),
                    ),
                    child: ChatText(item.body, color: item.failed ? p.text : p.onAccent, linkColor: item.failed ? p.link : p.onAccent),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                child: PbText(reason, variant: TextVariant.caption, tone: item.failed ? TextTone.dangerText : TextTone.textTertiary, align: TextAlign.end),
              ),
            ]),
          ),
        ),
        if (item.failed)
          Wrap(alignment: WrapAlignment.end, children: [
            PbButton(label: 'Retry', variant: ButtonVariant.plain, size: ButtonSize.sm, semanticLabel: 'Retry sending', onPressed: onRetry),
            PbButton(label: 'Delete', variant: ButtonVariant.plain, size: ButtonSize.sm, semanticLabel: 'Delete this message', onPressed: onDiscard),
          ]),
      ]),
    );
  }
}

/// "Asha is typing…" with three dots that breathe (still with Reduce Motion).
class TypingRow extends StatefulWidget {
  const TypingRow({super.key, required this.name});
  final String name;

  @override
  State<TypingRow> createState() => _TypingRowState();
}

class _TypingRowState extends State<TypingRow> with SingleTickerProviderStateMixin {
  late final AnimationController _dots = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _dots.stop();
      _dots.value = 0.5;
    } else if (!_dots.isAnimating) {
      _dots.repeat();
    }
  }

  @override
  void dispose() {
    _dots.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        liveRegion: true,
        label: '${widget.name} is typing',
        child: ExcludeSemantics(
          child: Row(children: [
            Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: Depth.raisedShadow(context),
                border: Depth.raisedBorder(context),
              ),
              child: AnimatedBuilder(
                animation: _dots,
                builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      width: 6,
                      height: 6,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.textTertiary.withValues(alpha: 0.35 + 0.65 * (0.5 + 0.5 * math.sin((_dots.value - i * 0.15) * 2 * math.pi))),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(child: PbText('${widget.name} is typing…', variant: TextVariant.footnote, tone: TextTone.textTertiary)),
          ]),
        ),
      ),
    );
  }
}

/// "Reconnecting…" while the socket is down (messages wait and go when it's back).
class ConnectionBanner extends StatelessWidget {
  const ConnectionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Reconnecting. Messages will send when you are back online.',
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(horizontal: context.spacing.gutter, vertical: 8),
          color: p.surfaceSunken,
          child: Row(children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.textSecondary)),
            const SizedBox(width: 10),
            const Expanded(child: PbText('Reconnecting… Messages send when you’re back.', variant: TextVariant.footnote, tone: TextTone.textSecondary)),
          ]),
        ),
      ),
    );
  }
}

/// The PrintBot tile with a dot: green when someone from support is online, amber when open but nobody is at the
/// desk, grey when away. The dot's meaning is always also said in words beside it.
class SupportAvatar extends StatelessWidget {
  const SupportAvatar({super.key, required this.config, this.size = 40});
  final ChatConfig config;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final dot = config.openNow ? (config.staffOnline ? p.success : p.warning) : p.textTertiary;
    return ExcludeSemantics(
      child: SizedBox(
        width: size + 2,
        height: size + 2,
        child: Stack(children: [
          BrandMark(size: size),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle, border: Border.all(color: p.surface, width: 2.5)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// "You can't use chat right now": the block, until when, and where else to get help.
class BlockedNotice extends StatelessWidget {
  const BlockedNotice({super.key, required this.block});
  final ChatBlock block;

  @override
  Widget build(BuildContext context) => PbBanner(
        tone: BannerTone.warning,
        title: "You can't use chat right now",
        text: '${blockedLine(block.until)} For help, open a request from Help and support or email $supportEmail.',
      );
}

/// The message box: grows with the text up to about five lines, a count near the limit, the send button (48 dp).
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.onSend,
    required this.maxLength,
    required this.maxLines,
    this.onChanged,
    this.enabled = true,
    this.busy = false,
    this.placeholder = 'Write a message',
    this.sendLabel = 'Send',
    this.error,
    this.focusNode,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final ValueChanged<String>? onChanged;
  final int maxLength, maxLines;
  final bool enabled, busy;
  final String placeholder, sendLabel;
  final String? error;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      // The composer rises with the keyboard.
      padding: EdgeInsets.only(bottom: keyboard),
      child: BottomBar(
        insetBottom: keyboard == 0,
        children: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final length = controller.text.runes.length;
              final nearLimit = length > maxLength - 200;
              final canSend = enabled && !busy && controller.text.trim().isNotEmpty;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                if (error != null) ...[
                  Semantics(liveRegion: true, child: PbText(error!, variant: TextVariant.footnote, tone: TextTone.dangerText)),
                  const SizedBox(height: 8),
                ],
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: IgnorePointer(
                      ignoring: !enabled,
                      child: Opacity(
                        opacity: enabled ? 1 : 0.5,
                        child: GrowingTextField(
                          controller: controller,
                          focusNode: focusNode,
                          placeholder: placeholder,
                          semanticLabel: 'Message',
                          maxLength: maxLength,
                          inputFormatters: [MaxLinesFormatter(maxLines)],
                          onChanged: onChanged,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SendButton(label: sendLabel, busy: busy, onPressed: canSend ? onSend : null),
                ]),
                if (nearLimit) ...[
                  const SizedBox(height: 6),
                  PbText(
                    characterCount(length, maxLength),
                    variant: TextVariant.caption,
                    tone: length > maxLength ? TextTone.dangerText : TextTone.textTertiary,
                    align: TextAlign.end,
                    tabular: true,
                  ),
                ],
              ]);
            },
          ),
        ],
      ),
    );
  }
}

/// Refuses an edit that would make the text longer than [maxLines] lines (`config.max_lines`).
class MaxLinesFormatter extends TextInputFormatter {
  MaxLinesFormatter(this.maxLines);
  final int maxLines;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      '\n'.allMatches(newValue.text).length + 1 > maxLines && newValue.text.length > oldValue.text.length ? oldValue : newValue;
}

/// The round send button (48 dp).
class SendButton extends StatelessWidget {
  const SendButton({super.key, required this.label, required this.onPressed, this.busy = false});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final enabled = onPressed != null;
    return Pressable(
      semanticLabel: label,
      excludeChildSemantics: true,
      onPressed: onPressed == null
          ? null
          : () {
              Haptics.tap();
              onPressed!();
            },
      builder: (context, pressed) => AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        width: touchTarget,
        height: touchTarget,
        decoration: BoxDecoration(
          color: enabled ? (pressed ? p.accentPressed : p.accent) : p.surfaceSunken,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: busy
            ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: p.onAccent))
            : Icon(LucideIcons.send_horizontal, size: 20, color: enabled ? p.onAccent : p.textTertiary),
      ),
    );
  }
}

/// "Earlier chats": ended conversations, newest first (up to five), each opens read-only.
class EarlierChats extends StatelessWidget {
  const EarlierChats({super.key, required this.items, required this.config, required this.onOpen});
  final List<ChatConversation> items;
  final ChatConfig config;
  final ValueChanged<ChatConversation> onOpen;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return ListSection(header: 'Earlier chats', children: [
      for (final conversation in items.take(5))
        ListRow(
          icon: LucideIcons.messages_square,
          iconTone: TileTone.neutral,
          title: config.topicLabel(conversation.topic) ?? (conversation.offline ? 'Message to PrintBot support' : 'Chat with PrintBot support'),
          subtitle: conversation.lastMessage,
          detail: formatDateTimeOf(conversation.lastMessageAt ?? conversation.updatedAt),
          onPressed: () => onOpen(conversation),
        ),
    ]);
  }
}

/// "What's it about?": the topics as chips (one at most; tapping the chosen one clears it).
class TopicChips extends StatelessWidget {
  const TopicChips({super.key, required this.topics, required this.value, required this.onChanged, required this.label, this.error});
  final List<ChatTopic> topics;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String label;
  final String? error;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: PbText(label, variant: TextVariant.subheadStrong)),
        const SizedBox(height: 8),
        ChipGroup(children: [
          for (final topic in topics) PbChip(label: topic.label, selected: value == topic.value, onPressed: () => onChanged(value == topic.value ? null : topic.value)),
        ]),
        if (error != null) ...[
          const SizedBox(height: 6),
          Semantics(liveRegion: true, child: PbText(error!, variant: TextVariant.footnote, tone: TextTone.dangerText)),
        ],
      ]);
}

/// "Which order? (optional)": a row that opens the account's recent orders.
class OrderChoiceRow extends StatelessWidget {
  const OrderChoiceRow({super.key, required this.value, required this.onPressed});
  final ChatOrderChoice? value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ListSection(children: [
        ListRow(
          icon: LucideIcons.receipt_text,
          iconTone: TileTone.brand,
          title: 'Which order?',
          subtitle: value?.label ?? 'Optional · not about an order',
          onPressed: onPressed,
        ),
      ]);
}
