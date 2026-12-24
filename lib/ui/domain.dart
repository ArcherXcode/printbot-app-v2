import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/api/json.dart';
import '../core/format.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../data/status.dart';
import 'containers.dart';
import 'foundation.dart';
import 'page_header.dart';

/// expoPrintbotApp lib/checkout/services.ts `SERVICE_TILES`.
class ServiceInfo {
  const ServiceInfo(this.label, this.blurb, this.icon, this.tone);
  final String label, blurb;
  final IconData icon;
  final TileTone tone;
}

const serviceOrder = ['NORMAL_PRINT', 'PASSPORT_PHOTOS', 'LEGAL_DOCUMENTS', 'ARCHITECTURAL_DESIGN_PRINT', 'HARD_BINDING', 'STATIONERY_ITEMS'];

ServiceInfo serviceInfo(Object? serviceType) => switch ('$serviceType') {
      'NORMAL_PRINT' => const ServiceInfo('Documents', 'PDF or Word', LucideIcons.file_text, TileTone.documents),
      'PASSPORT_PHOTOS' => const ServiceInfo('Photos', 'Passport & prints', LucideIcons.image, TileTone.photos),
      'ARCHITECTURAL_DESIGN_PRINT' => const ServiceInfo('Large format', 'A0 – A3 plans', LucideIcons.ruler, TileTone.largeFormat),
      'HARD_BINDING' => const ServiceInfo('Hard binding', 'Thesis & reports', LucideIcons.book_open, TileTone.binding),
      'STATIONERY_ITEMS' => const ServiceInfo('Stationery', 'Files, pens & more', LucideIcons.pencil, TileTone.stationery),
      'LEGAL_DOCUMENTS' => const ServiceInfo('Legal documents', 'End-to-end encrypted', LucideIcons.file_lock, TileTone.legal),
      _ => const ServiceInfo('Print', '', LucideIcons.printer, TileTone.documents),
    };

ServiceKey serviceKeyOf(TileTone tone) => switch (tone) {
      TileTone.photos => ServiceKey.photos,
      TileTone.binding => ServiceKey.binding,
      TileTone.largeFormat => ServiceKey.largeFormat,
      TileTone.stationery => ServiceKey.stationery,
      TileTone.legal => ServiceKey.legal,
      _ => ServiceKey.documents,
    };

/// The icon of an order's status chip on a brand header (expoPrintbotApp lib/orders/statusIcons.ts); the chip's text
/// says the status.
IconData orderStatusIcon(Object? status) => switch (normalizeStatus(status)) {
      'PAID' || 'ACCEPTED' => LucideIcons.clock,
      'PRINTING' => LucideIcons.printer,
      'READY' => LucideIcons.package_check,
      'COMPLETED' => LucideIcons.circle_check,
      'UNCOLLECTED' => LucideIcons.package_x,
      'REFUND_PENDING' || 'REFUNDED' => LucideIcons.rotate_ccw,
      _ => LucideIcons.circle_x,
    };

/// Order row (expoPrintbotApp components/ui/OrderRow.tsx): service-coloured icon tile, title, mono ref + meta, status
/// pill, amount, and a chevron or one action. A raised card by default; `card: false` for rows inside a ListSection.
class OrderRow extends StatelessWidget {
  const OrderRow({
    super.key,
    required this.title,
    this.reference,
    this.meta,
    this.serviceType,
    this.status,
    this.audience = Audience.customer,
    this.statusLabel,
    this.amount,
    this.time,
    this.timeTone = TextTone.textTertiary,
    this.action,
    this.onPressed,
    this.highlighted = false,
    this.selected = false,
    this.card = true,
    this.separator = false,
    this.semanticLabel,
    this.semanticHint = 'Opens the order',
  });

  final String title;
  final String? reference, meta, statusLabel, amount, time, semanticLabel;

  /// What tapping does, for screen readers (the shop's rows say "Opens the print ticket").
  final String semanticHint;
  final Object? serviceType, status;
  final Audience audience;
  final TextTone timeTone;
  final Widget? action;
  final VoidCallback? onPressed;
  final bool highlighted, card, separator;

  /// The order open beside the list (list–detail on tablets and foldables): an accent outline, so the tinted status
  /// pill keeps its shape ([highlighted] tints the whole card, for a new order).
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final service = serviceInfo(serviceType);
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final inner = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(children: [
        IconTile(service.icon, tone: service.tone, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: PbText(title, variant: TextVariant.bodyStrong, maxLines: large ? 3 : 1)),
              if (amount != null) ...[const SizedBox(width: 10), PbText(amount!, variant: TextVariant.bodyStrong, tabular: true)],
            ]),
            if (reference != null || meta != null) ...[
              const SizedBox(height: 3),
              Text.rich(
                TextSpan(children: [
                  if (reference != null) TextSpan(text: reference, style: PbText.styleOf(context, TextVariant.mono, color: p.textSecondary)),
                  if (meta != null) TextSpan(text: '${reference != null ? ' · ' : ''}$meta'),
                ]),
                style: PbText.styleOf(context, TextVariant.footnote, color: p.textSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (status != null || time != null) ...[
              const SizedBox(height: 7),
              // Full width, so the time sits at the content's right edge under the amount (RN `justifyContent:
              // "space-between"`); it wraps under the pill at large text. With an action button (the shop's board) the
              // content ends wherever the button's width puts it, so there the time follows the pill instead of floating.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: action != null ? WrapAlignment.start : WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    if (status != null) StatusBadge(status: status, audience: audience, label: statusLabel),
                    if (time != null) PbText(time!, variant: TextVariant.footnote, tone: timeTone, tabular: true, maxLines: 2),
                  ],
                ),
              ),
            ],
          ]),
        ),
        if (action != null) ...[const SizedBox(width: 12), action!] else if (onPressed != null) ...[const SizedBox(width: 12), const RowChevron()],
      ]),
    );
    final bg = highlighted ? p.accentSubtle : p.surface;
    final body = SurfaceScope(
      level: SurfaceLevel.surface,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        inner,
        if (!card && separator) Container(height: 0.6, margin: const EdgeInsets.only(left: 16 + 40 + 12), color: p.border),
      ]),
    );
    final decorated = AnimatedContainer(
      duration: Motion.of(context, const Duration(milliseconds: 400)),
      decoration: card ? Depth.raised(context, color: bg) : BoxDecoration(color: bg),
      // Drawn over the content, so the outline doesn't move it.
      foregroundDecoration: selected
          ? BoxDecoration(borderRadius: card ? BorderRadius.circular(context.radii.card) : null, border: Border.all(color: p.accent, width: 1.5))
          : null,
      child: body,
    );
    Widget result = decorated;
    if (onPressed != null) {
      result = PressableScale(
        semanticLabel: semanticLabel,
        semanticHint: semanticHint,
        scaleTo: card && action == null ? Motion.pressScale : 1,
        onPressed: () {
          Haptics.select();
          onPressed!();
        },
        builder: (context, pressed, child) => card ? child : ColoredBox(color: pressed ? p.surfaceSunken : bg, child: child),
        child: decorated,
      );
    }
    return card ? Padding(padding: context.gutter, child: result) : result;
  }
}

/// Shop card (expoPrintbotApp components/ui/ShopCard.tsx): initials avatar, name, distance, rating, "Ready in ~6 min",
/// queue, address, open pill and the shop's offer.
class ShopCard extends StatelessWidget {
  const ShopCard({super.key, required this.name, required this.isOpen, required this.onPressed, this.address, this.closedLabel, this.rating, this.ratingCount = 0, this.distance, this.eta, this.queueLength, this.badge, this.offer});
  final String name;
  final String? address, closedLabel, distance, eta, badge, offer;
  final bool isOpen;
  final double? rating;
  final int ratingCount;
  final int? queueLength;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final rated = rating != null && ratingCount > 0;
    final status = isOpen ? 'Open' : (closedLabel ?? 'Closed');
    final ready = isOpen && eta != null ? 'Ready in ~$eta' : null;
    final queue = isOpen && (queueLength ?? 0) > 0 ? '$queueLength in queue' : null;
    final label = [
      name,
      status,
      ready,
      queue,
      rated ? 'rated ${rating!.toStringAsFixed(1)} from $ratingCount reviews' : 'new shop',
      if (distance != null) '$distance away',
      badge,
      if (offer != null) 'Offer: $offer',
    ].whereType<String>().join(', ');
    return Padding(
      padding: context.gutter,
      child: PressableScale(
        semanticLabel: label,
        semanticHint: 'Opens the shop',
        excludeChildSemantics: true,
        onPressed: () {
          Haptics.select();
          onPressed();
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: Depth.raised(context),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Avatar(name: name, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: PbText(name, variant: TextVariant.headline, maxLines: 2)),
                  if (distance != null) ...[const SizedBox(width: 12), PbText(distance!, variant: TextVariant.subheadStrong, tone: TextTone.textSecondary, tabular: true)],
                ]),
                const SizedBox(height: 4),
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 2, children: [
                  if (rated) Icon(Icons.star_rounded, size: 15, color: p.warning),
                  PbText(rated ? '${rating!.toStringAsFixed(1)} ($ratingCount)' : 'New shop', variant: TextVariant.subhead, tone: TextTone.textSecondary, tabular: true),
                  if (ready != null) PbText('· $ready', variant: TextVariant.subhead, tone: TextTone.textSecondary, tabular: true),
                  if (queue != null) PbText('· $queue', variant: TextVariant.subhead, tone: TextTone.textSecondary, tabular: true),
                ]),
                if (address != null && address!.isNotEmpty) ...[const SizedBox(height: 4), PbText(address!, variant: TextVariant.footnote, tone: TextTone.textTertiary, maxLines: 1)],
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  Pill(label: status, tone: isOpen ? StatusTone.success : StatusTone.neutral),
                  if (badge != null) Pill(label: badge!, tone: StatusTone.accent, dot: false),
                  if (offer != null)
                    Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: p.successSubtle, borderRadius: BorderRadius.circular(999)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(LucideIcons.ticket_percent, size: 12, color: p.successText),
                        const SizedBox(width: 5),
                        Flexible(child: PbText(offer!, variant: TextVariant.captionStrong, color: p.successText, maxLines: 1, maxScale: 1.4)),
                      ]),
                    ),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The tile behind a service, filled with the service's own colour ([tone]) with a hairline a shade darker; its icon
/// sits on a surface-coloured tile. An accent ring when [selected]. Without a tone: a neutral fill on a card, a raised
/// card on the canvas.
BoxDecoration serviceTileDecoration(BuildContext context, {bool selected = false, TileTone? tone}) {
  final p = context.pb;
  final ring = selected ? Border.all(color: p.accent, width: 2) : null;
  if (tone != null) {
    final c = tileColors(context, tone);
    return BoxDecoration(
      color: c.bg,
      borderRadius: BorderRadius.circular(context.radii.card),
      border: ring ?? Border.all(color: Color.alphaBlend(c.fg.withValues(alpha: 0.12), c.bg)),
    );
  }
  if (SurfaceScope.of(context) == SurfaceLevel.canvas) {
    final raised = Depth.raised(context);
    return raised.copyWith(border: ring ?? raised.border ?? Border.all(color: Colors.transparent));
  }
  return BoxDecoration(
    color: context.isDark ? p.surfaceSunken : p.canvas,
    borderRadius: BorderRadius.circular(context.radii.card),
    border: ring ?? Border.all(color: context.isDark ? Colors.transparent : p.border),
  );
}

/// Service tile (website/web app v5 ServiceTile): a tile in the service's colour with its icon, the name and a
/// one-line hint; an accent ring when selected.
class ServiceTile extends StatelessWidget {
  const ServiceTile({
    super.key,
    required this.label,
    required this.icon,
    required this.tone,
    this.hint,
    this.spoken,
    this.semanticHint,
    this.onPressed,
    this.selected = false,
    this.disabled = false,
  });
  final String label;
  final String? hint;

  /// What a screen reader says instead of the short [label] and [hint].
  final String? spoken;

  /// What tapping does, for screen readers (accessibilityHint): "Shows shops that offer it".
  final String? semanticHint;
  final IconData icon;
  final TileTone tone;
  final VoidCallback? onPressed;
  final bool selected, disabled;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      semanticLabel: spoken ?? (hint != null ? '$label, $hint' : label),
      semanticHint: semanticHint,
      selected: selected,
      excludeChildSemantics: true,
      onPressed: disabled || onPressed == null
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      child: Opacity(
        opacity: disabled ? 0.5 : 1,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.press),
          // The 2 dp selection ring replaces the 1 dp hairline: one less dp of padding keeps the content still.
          padding: EdgeInsets.all(selected ? 9 : 10),
          constraints: const BoxConstraints(minHeight: 100),
          decoration: serviceTileDecoration(context, selected: selected, tone: tone),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon, tone: tone, size: 36, iconSize: 18, background: context.pb.surface),
            const SizedBox(height: 10),
            // One line each, so the tiles of a row match; on a narrow phone a long name is drawn a little smaller.
            FittedBox(fit: BoxFit.scaleDown, child: PbText(label, variant: TextVariant.subheadStrong, weight: FontWeight.w600, maxLines: 1, maxScale: 1.4)),
            if (hint != null) ...[const SizedBox(height: 2), FittedBox(fit: BoxFit.scaleDown, child: PbText(hint!, variant: TextVariant.caption, weight: FontWeight.w400, tone: TextTone.textSecondary, maxLines: 1, maxScale: 1.6))],
          ]),
        ),
      ),
    );
  }
}

/// Three tiles per row (two with large text), all the same width; a short last row keeps it.
class ServiceTileGrid extends StatelessWidget {
  const ServiceTileGrid({super.key, required this.children, this.inset = true});
  final List<Widget> children;
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final perRow = MediaQuery.textScalerOf(context).scale(10) > 11.5 ? 2 : 3;
    final gap = perRow == 3 ? 8.0 : 12.0;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += perRow) {
      rows.add(IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var n = 0; n < perRow; n++) ...[
            if (n > 0) SizedBox(width: gap),
            Expanded(child: i + n < children.length ? children[i + n] : const SizedBox()),
          ],
        ]),
      ));
    }
    final grid = Column(children: spaced(rows, gap));
    return inset ? Padding(padding: context.gutter, child: grid) : grid;
  }
}

/// Pickup ticket (expoPrintbotApp components/ui/PickupTicket.tsx): shop + status pill, the big mono code, "Valid until"
/// and "New code", a dashed perforation between two half-circle notches, and a footer (ref · facts).
class PickupTicket extends StatelessWidget {
  const PickupTicket({super.key, required this.code, this.shopName, this.status, this.validUntil, this.onRegenerate, this.regenerating = false, this.reference, this.meta = const [], this.onPressed, this.notchColor, this.inset = true, this.preview = false});
  final String? code, shopName, reference;
  final Object? status;
  final DateTime? validUntil;
  final VoidCallback? onRegenerate, onPressed;
  final bool regenerating, inset, preview;
  final List<String?> meta;
  final Color? notchColor;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final until = validUntil != null ? formatDateTime(validUntil) : null;
    final spoken = code?.split('').join(' ') ?? '';
    final facts = meta.whereType<String>().where((s) => s.isNotEmpty).toList();
    final hole = notchColor ?? p.canvas;
    final body = SurfaceScope(
      level: SurfaceLevel.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            if (shopName != null || status != null)
              stacked
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [PbText(shopName ?? '', variant: TextVariant.headline), const SizedBox(height: 8), if (status != null) StatusBadge(status: status)])
                  : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: PbText(shopName ?? '', variant: TextVariant.headline, maxLines: 2)),
                      if (status != null) ...[const SizedBox(width: 12), StatusBadge(status: status)],
                    ]),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const PbText('Pickup code', variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
              const SizedBox(height: 2),
              if (code != null)
                Semantics(
                  label: 'Pickup code $spoken',
                  excludeSemantics: true,
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: preview ? PbText(code!, variant: TextVariant.code) : SelectionArea(child: PbText(code!, variant: TextVariant.code))),
                )
              else
                const Padding(padding: EdgeInsets.only(top: 4), child: PbText("Your code isn't available right now. Get a new one.", variant: TextVariant.callout, tone: TextTone.textSecondary)),
            ]),
            stacked
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_validText(until), const SizedBox(height: 8), ?_newCode(context)])
                : Row(children: [Expanded(child: _validText(until)), if (_newCode(context) case final button?) ...[const SizedBox(width: 12), button]]),
          ], 12)),
        ),
        SizedBox(
          height: 20,
          child: Stack(clipBehavior: Clip.hardEdge, children: [
            Positioned.fill(left: 15, right: 15, child: CustomPaint(painter: _DashPainter(p.borderStrong))),
            Positioned(left: -11, top: 0, child: _Notch(color: hole, border: notchColor == null ? p.border : null)),
            Positioned(right: -11, top: 0, child: _Notch(color: hole, border: notchColor == null ? p.border : null)),
          ]),
        ),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Row(children: [
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  if (reference != null) TextSpan(text: reference, style: PbText.styleOf(context, TextVariant.mono, color: p.text)),
                  if (facts.isNotEmpty) TextSpan(text: '${reference != null ? '  ·  ' : ''}${facts.join('  ·  ')}'),
                ]),
                style: PbText.styleOf(context, TextVariant.footnote, color: p.textSecondary),
                maxLines: stacked ? 3 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (onPressed != null) ...[const SizedBox(width: 12), const RowChevron()],
          ]),
        ),
      ]),
    );
    // The dark-mode outline is painted above the content so it isn't hidden at the rounded corners.
    Widget ticket = Container(
      decoration: Depth.raisedFill(context, radius: context.radii.ticket),
      foregroundDecoration: Depth.outline(context, Depth.raisedBorder(context), radius: context.radii.ticket),
      clipBehavior: Clip.antiAlias,
      child: body,
    );
    if (preview) {
      ticket = ExcludeSemantics(child: IgnorePointer(child: ticket));
    } else if (onPressed != null) {
      ticket = PressableScale(
        semanticLabel: [shopName, 'ready to collect', if (code != null) 'pickup code $spoken', reference].whereType<String>().join(', '),
        semanticHint: 'Opens the order',
        excludeChildSemantics: true,
        onPressed: () {
          Haptics.select();
          onPressed!();
        },
        child: ticket,
      );
    }
    return inset ? Padding(padding: context.gutter, child: ticket) : ticket;
  }

  Widget _validText(String? until) => PbText(until != null ? 'Show it at the counter. Valid until $until.' : 'Show it at the counter.', variant: TextVariant.footnote, tone: TextTone.textSecondary);

  Widget? _newCode(BuildContext context) {
    if (onRegenerate == null || preview) return null;
    final p = context.pb;
    return Semantics(
      button: true,
      label: 'Get a new pickup code',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: regenerating
            ? null
            : () {
                Haptics.select();
                onRegenerate!();
              },
        child: Opacity(
          opacity: regenerating ? 0.5 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.accentSubtle, borderRadius: BorderRadius.circular(999)),
            child: PbText(regenerating ? 'Getting a code…' : 'New code', variant: TextVariant.footnoteStrong, tone: TextTone.accentText),
          ),
        ),
      ),
    );
  }
}

class _Notch extends StatelessWidget {
  const _Notch({required this.color, this.border});
  final Color color;
  final Color? border;
  @override
  Widget build(BuildContext context) => Container(
        width: 22,
        height: 20,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: border != null ? Border.all(color: border!) : null),
      );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    final y = size.height / 2;
    for (double x = 0; x < size.width; x += 11) {
      canvas.drawLine(Offset(x, y), Offset((x + 6).clamp(0, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// Vertical status timeline with times (expoPrintbotApp components/ui/OrderTimeline.tsx): done steps solid, the current
/// one ringed, upcoming hollow. Built from the order's JSON as `GET /orders/:id` returns it. Dots and rails ease to a
/// new status (an order that's polled moves on while it's open).
class OrderTimeline extends StatelessWidget {
  const OrderTimeline({super.key, required this.order, this.audience = Audience.customer, this.formatTime = formatDateTime});
  final Json order;
  final Audience audience;

  /// How a step's time reads (RN `formatTime`): the customer's "24 Oct, 3:42 pm" by default; admin passes
  /// `formatAdminDateTime` ("24 Oct 2026, 15:42").
  final String? Function(DateTime? time) formatTime;

  List<({String key, String label, DateTime? time, String state, bool warning})> _steps() {
    final status = normalizeStatus(order['status']);
    final refund = asJson(order['refund']);
    final declined = refund['status'] == 'rejected' ? [(key: 'refund', label: 'Refund declined', time: null as DateTime?, state: 'done', warning: true)] : <({String key, String label, DateTime? time, String state, bool warning})>[];
    final admin = audience == Audience.admin;
    if (isCancelledStatus(status)) {
      final refunded = status == 'REFUNDED' || refund['status'] == 'processed';
      final by = order['cancelled_by'];
      return [
        (key: 'paid', label: 'Paid', time: asDate(order['created_at']), state: 'done', warning: false),
        (
          key: 'cancelled',
          label: by == 'admin' ? 'Cancelled by PrintBot' : (by == 'vendor' ? 'Cancelled by the shop' : 'Expired — not ready in time'),
          time: asDate(refund['created_at']),
          state: 'done',
          warning: true,
        ),
        ...(declined.isNotEmpty
            ? declined
            : [(key: 'refund', label: refunded ? 'Refunded' : (admin ? 'Refund pending' : 'Refund in progress'), time: refunded ? asDate(refund['processed_at']) : null, state: refunded ? 'done' : 'current', warning: false)]),
      ];
    }
    if (status == 'UNCOLLECTED') {
      return [
        (key: 'paid', label: 'Paid', time: asDate(order['created_at']), state: 'done', warning: false),
        (key: 'accepted', label: 'Accepted by the shop', time: asDate(order['accepted_at']), state: 'done', warning: false),
        (key: 'printing', label: 'Printing', time: asDate(order['printing_at']), state: 'done', warning: false),
        (key: 'ready', label: admin ? 'Ready' : 'Ready to collect', time: asDate(order['ready_at']), state: 'done', warning: false),
        (key: 'uncollected', label: 'Not collected — pickup window closed', time: asDate(order['uncollected_at']), state: 'done', warning: true),
        ...declined,
      ];
    }
    final current = trackerStep(status);
    final entries = [
      ('paid', 'Paid', order['created_at']),
      ('accepted', 'Accepted by the shop', order['accepted_at']),
      ('printing', 'Printing', order['printing_at']),
      ('ready', admin ? 'Ready' : 'Ready to collect', order['ready_at']),
      ('collected', 'Collected', order['completed_at']),
    ];
    final steps = [
      for (var i = 0; i < entries.length; i++)
        (
          key: entries[i].$1,
          label: entries[i].$2,
          time: asDate(entries[i].$3),
          state: (i + 1 < current || current == entries.length) ? 'done' : (i + 1 == current ? 'current' : 'upcoming'),
          warning: false,
        ),
    ];
    return status == 'COMPLETED' ? [...steps, ...declined] : steps;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final steps = _steps();
    return Padding(
      padding: context.gutter,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: Depth.raised(context),
        child: Column(children: [
          for (var i = 0; i < steps.length; i++)
            Builder(builder: (context) {
              final step = steps[i];
              final last = i == steps.length - 1;
              final upcoming = step.state == 'upcoming';
              final color = step.warning ? p.warning : p.accent;
              final nextDone = !last && steps[i + 1].state != 'upcoming';
              final formatted = upcoming || step.time == null ? null : formatTime(step.time);
              final time = formatted == null || formatted.isEmpty ? null : formatted;
              return Semantics(
                container: true,
                label: '${step.label}${step.state == 'current' ? ', current step' : (upcoming ? ', not yet' : '')}${time != null ? ', $time' : ''}',
                excludeSemantics: true,
                child: IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(
                      width: 12,
                      child: Column(children: [
                        AnimatedContainer(
                          duration: Motion.of(context, const Duration(milliseconds: 200)),
                          margin: const EdgeInsets.only(top: 4),
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: upcoming ? p.surface : color,
                            shape: BoxShape.circle,
                            border: Border.all(color: upcoming ? p.borderStrong : color, width: 2),
                            boxShadow: step.state == 'current' ? [BoxShadow(color: p.accentSubtle, spreadRadius: 4)] : null,
                          ),
                        ),
                        if (!last)
                          Expanded(
                            child: AnimatedContainer(
                              duration: Motion.of(context, const Duration(milliseconds: 200)),
                              width: 2,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              constraints: const BoxConstraints(minHeight: 12),
                              decoration: BoxDecoration(color: nextDone ? p.accent : p.border, borderRadius: BorderRadius.circular(1)),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: last ? 0 : 16),
                        // The step first, its time at the right edge; with large text the time gives way and wraps.
                        child: Builder(builder: (context) {
                          final label = PbText(step.label, variant: step.state == 'current' ? TextVariant.subheadStrong : TextVariant.subhead, tone: upcoming ? TextTone.textTertiary : TextTone.text);
                          if (time == null) return Align(alignment: AlignmentDirectional.topStart, child: label);
                          return RowLabels(top: true, label: label, value: PbText(time, variant: TextVariant.footnote, tone: TextTone.textTertiary, tabular: true, align: TextAlign.right));
                        }),
                      ),
                    ),
                  ]),
                ),
              );
            }),
        ]),
      ),
    );
  }
}

/// Labelled step tracker (expoPrintbotApp components/ui/StepHeader.tsx `StepTracker`): numbered dots joined by a rail,
/// done steps ticked, the current one filled with a soft halo, upcoming outlined.
class StepTracker extends StatelessWidget {
  const StepTracker({super.key, required this.steps, required this.current});
  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final last = steps.length - 1;
    return Semantics(
      container: true,
      label: 'Step $current of ${steps.length}: ${steps[(current - 1).clamp(0, last)]}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < steps.length; i++)
            Expanded(
              child: Builder(builder: (context) {
                final n = i + 1;
                final state = n < current ? 'done' : (n == current ? 'current' : 'upcoming');
                final railBefore = i == 0 ? Colors.transparent : (n <= current ? p.accent : p.border);
                final railAfter = i == last ? Colors.transparent : (n < current ? p.accent : p.border);
                return Column(children: [
                  Row(children: [
                    Expanded(child: Container(height: 2, decoration: BoxDecoration(color: railBefore, borderRadius: BorderRadius.circular(1)))),
                    AnimatedContainer(
                      duration: Motion.of(context, Motion.sheet),
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: state == 'current' ? p.accentSubtle : Colors.transparent, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: state == 'upcoming' ? p.surface : p.accent,
                          shape: BoxShape.circle,
                          border: state == 'upcoming' ? Border.all(color: p.borderStrong, width: 1.5) : null,
                        ),
                        alignment: Alignment.center,
                        child: state == 'done'
                            ? Icon(LucideIcons.check, size: 14, color: p.onAccent)
                            : PbText('$n', variant: TextVariant.captionStrong, tone: state == 'current' ? TextTone.onAccent : TextTone.textTertiary, tabular: true, maxScale: 1),
                      ),
                    ),
                    Expanded(child: Container(height: 2, decoration: BoxDecoration(color: railAfter, borderRadius: BorderRadius.circular(1)))),
                  ]),
                  const SizedBox(height: 4),
                  PbText(
                    steps[i],
                    variant: state == 'current' ? TextVariant.captionStrong : TextVariant.caption,
                    tone: state == 'current' ? TextTone.text : (state == 'done' ? TextTone.textSecondary : TextTone.textTertiary),
                    align: TextAlign.center,
                    maxLines: 2,
                    maxScale: 1.3,
                  ),
                ]);
              }),
            ),
        ]),
      ),
    );
  }
}

const checkoutSteps = ['Shop', 'Files', 'Options', 'Review'];

/// "Step 2 of 4 · Files" with one pill segment per step (expoPrintbotApp components/ui/ProgressSteps.tsx).
class ProgressSteps extends StatelessWidget {
  const ProgressSteps({super.key, required this.current, this.steps = checkoutSteps, this.onBrand = false});
  final int current;
  final List<String> steps;
  final bool onBrand;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final label = steps[(current - 1).clamp(0, steps.length - 1)];
    return Semantics(
      container: true,
      label: 'Step $current of ${steps.length}: $label',
      excludeSemantics: true,
      child: Padding(
        padding: context.gutter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PbText('Step $current of ${steps.length} · $label', variant: TextVariant.footnoteStrong, tone: onBrand ? TextTone.onBrandSecondary : TextTone.textSecondary),
          const SizedBox(height: 8),
          Row(children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.sheet),
                  height: 4,
                  decoration: BoxDecoration(
                    color: i < current ? (onBrand ? p.onBrand : p.accent) : (onBrand ? p.brandOverlay : p.border),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ]),
        ]),
      ),
    );
  }
}

/// Two-line nav bar title (expoPrintbotApp components/ui/StepHeader.tsx `NavTitle`): the title and a quieter second
/// line, or a small tag in the service colour.
class NavTitle extends StatelessWidget {
  const NavTitle({super.key, required this.title, this.subtitle, this.tone, this.icon});
  final String title;
  final String? subtitle;
  final TileTone? tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tint = tone != null ? tileColors(context, tone!) : null;
    return Semantics(
      header: true,
      label: [title, subtitle].whereType<String>().join(', '),
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        HeaderTitle(title),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          tint != null
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(999)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icon != null) ...[Icon(icon, size: 11, color: tint.fg), const SizedBox(width: 4)],
                    Flexible(child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PbText.styleOf(context, TextVariant.captionStrong, color: tint.fg).copyWith(fontSize: 11, height: 15 / 11))),
                  ]),
                )
              : HeaderSubtitle(subtitle!),
        ],
      ]),
    );
  }
}
