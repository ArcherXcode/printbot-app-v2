import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'common.dart';
import 'orders_data.dart';

const _labels = ['Bad', 'Not great', 'Okay', 'Good', 'Great'];

/// Rate the shop after collection (expoPrintbotApp components/orders/RatingCard.tsx): one tap on a star sends it; an
/// optional comment can be added first. Once rated (or right after the tap), the stars and comment are shown; the
/// stars fill in one after the other.
class RatingCard extends ConsumerStatefulWidget {
  const RatingCard({super.key, required this.order});
  final Json order;

  @override
  ConsumerState<RatingCard> createState() => _RatingCardState();
}

class _RatingCardState extends ConsumerState<RatingCard> {
  final _comment = TextEditingController();
  bool _showComment = false, _sending = false;
  int? _sent;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _rate(int rating) async {
    final orderId = asString(widget.order['id']) ?? '';
    Haptics.success();
    setState(() {
      _sent = rating;
      _sending = true;
    });
    try {
      await submitOrderReview(ref.read(apiClientProvider), orderId, rating, _comment.text);
      Toasts.success('Rating sent', description: 'It helps other customers choose a shop.');
      invalidateOrder(ref, orderId);
    } catch (error) {
      if (mounted) setState(() => _sent = null);
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final vendorName = asString(asJson(order['vendor'])['business_legal_name']);
    final review = asJson(order['review']);
    final existing = asInt(review['rating']) ?? _sent;
    final Widget card;
    if (existing != null && existing > 0) {
      final comment = asString(review['comment']);
      card = PbCard(
        key: const ValueKey('rated'),
        flat: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _Head(title: 'Your rating', subtitle: vendorName, subtitleLines: 1),
          _Stars(value: existing, animate: _sent != null),
          if (comment != null) PbText('“$comment”', variant: TextVariant.subhead, tone: TextTone.textSecondary),
        ], 12)),
      );
    } else if (asBool(order['can_review']) != true) {
      return const SizedBox.shrink();
    } else {
      card = PbCard(
        key: const ValueKey('rate'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          _Head(
            title: 'Rate ${vendorName ?? 'the shop'}',
            subtitle: _showComment ? 'Add your comment, then tap a star to send.' : 'Tap a star to send your rating.',
          ),
          _Stars(value: 0, onRate: _rate, disabled: _sending),
          AnimatedSize(
            duration: Motion.of(context, const Duration(milliseconds: 200)),
            curve: Motion.ease,
            alignment: Alignment.topCenter,
            child: _showComment
                ? FadeSlideIn(
                    child: PbTextField(
                      label: 'Comment (optional)',
                      controller: _comment,
                      placeholder: 'What went well? What could be better?',
                      maxLines: null,
                      maxLength: 500,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [LengthLimitingTextInputFormatter(500)],
                    ),
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: Pressable(
                      semanticLabel: 'Add a comment first',
                      excludeChildSemantics: true,
                      onPressed: () {
                        Haptics.select();
                        setState(() => _showComment = true);
                      },
                      builder: (context, pressed) => AnimatedOpacity(
                        duration: const Duration(milliseconds: 100),
                        opacity: pressed ? 0.5 : 1,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 44),
                          alignment: Alignment.centerLeft,
                          child: const PbText('Add a comment first', variant: TextVariant.subheadStrong, tone: TextTone.link),
                        ),
                      ),
                    ),
                  ),
          ),
        ], 12)),
      );
    }
    return SmoothSwitcher(child: card);
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.title, this.subtitle, this.subtitleLines});
  final String title;
  final String? subtitle;
  final int? subtitleLines;

  @override
  Widget build(BuildContext context) => Row(children: [
        const IconTile(LucideIcons.star, tone: TileTone.warning, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(header: true, child: PbText(title, variant: TextVariant.headline, maxLines: 2)),
            if (subtitle != null) PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: subtitleLines),
          ]),
        ),
      ]);
}

/// Interactive: five tinted 48 pt star buttons spread across the card (sunken at rest, warning tint when pressed).
/// Read-only: filled stars in a row.
class _Stars extends StatelessWidget {
  const _Stars({required this.value, this.onRate, this.disabled = false, this.animate = false});
  final int value;
  final ValueChanged<int>? onRate;
  final bool disabled, animate;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    if (onRate == null) {
      return Semantics(
        container: true,
        label: '$value out of 5 stars',
        excludeSemantics: true,
        child: Row(children: [
          for (var star = 1; star <= 5; star++) ...[
            if (star > 1) const SizedBox(width: 4),
            if (animate && star <= value)
              StaggeredIn(index: star, child: Icon(Icons.star_rounded, size: 26, color: p.warning))
            else
              star <= value ? Icon(Icons.star_rounded, size: 26, color: p.warning) : Icon(LucideIcons.star, size: 24, color: p.borderStrong),
          ],
        ]),
      );
    }
    return Row(children: [
      for (var star = 1; star <= 5; star++) ...[
        if (star > 1) const SizedBox(width: 8),
        Expanded(
          child: Pressable(
            semanticLabel: '$star star${star == 1 ? '' : 's'}, ${_labels[star - 1]}',
            excludeChildSemantics: true,
            onPressed: disabled ? null : () => onRate!(star),
            builder: (context, pressed) => AnimatedContainer(
              duration: Motion.of(context, const Duration(milliseconds: 120)),
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: pressed ? p.warningSubtle : p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile)),
              child: Opacity(
                opacity: disabled ? 0.5 : 1,
                child: pressed ? Icon(Icons.star_rounded, size: 28, color: p.warning) : Icon(LucideIcons.star, size: 26, color: p.textTertiary),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}
