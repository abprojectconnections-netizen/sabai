import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Tone of a server status code. Every module uses this table, so "PAID" or "REJECTED" has one colour in the whole app.
StatusTone statusTone(String status) => switch (status) {
      'PAID' || 'CONFIRMED' || 'COMPLETED' || 'APPROVED' || 'RESOLVED' || 'ACTIVE' => StatusTone.success,
      'IN_PROGRESS' || 'PROCESSING' || 'PAYOUT_PROCESSING' => StatusTone.info,
      'REJECTED' || 'FAILED' || 'SUSPENDED' => StatusTone.danger,
      'OPEN' ||
      'IN_REVIEW' ||
      'UNDER_REVIEW' ||
      'REQUESTED' ||
      'CALCULATED' ||
      'ON_HOLD' ||
      'PENDING' ||
      'PENDING_PAYMENT' ||
      'PENDING_SUPPLIER_CONFIRMATION' ||
      'CANCELLATION_REQUESTED' ||
      'NOT_STARTED' =>
        StatusTone.warning,
      _ => StatusTone.neutral,
    };

/// Read-only label. It is deliberately not a Material `Chip`, which looks like something to press.
class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, this.tone = StatusTone.neutral, this.labelKey});

  final String label;
  final StatusTone tone;
  final Key? labelKey;

  @override
  Widget build(BuildContext context) {
    final c = SabaiStatusColors.of(context).tone(tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(color: c.bg, shape: const StadiumBorder()),
      child: Text(label, key: labelKey, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: c.fg, fontWeight: FontWeight.w700)),
    );
  }
}

/// Card of one work item (booking, refund, partner): title and status on top, details below.
class RecordCard extends StatelessWidget {
  const RecordCard({super.key, required this.title, this.status, this.onTap, required this.children});

  final String title;
  final Widget? status;
  final VoidCallback? onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(SabaiSpace.page),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                if (status != null) ...[const SizedBox(width: 8), status!],
              ]),
              const SizedBox(height: 4),
              ...children,
            ]),
          ),
        ),
      );
}

/// Buttons of a card: wraps on narrow phones instead of overflowing.
class CardActions extends StatelessWidget {
  const CardActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(spacing: 8, runSpacing: 8, children: children),
      );
}

/// End of a paged list: how many are shown and "load more".
class ListFooter extends StatelessWidget {
  const ListFooter({super.key, required this.shown, required this.total, this.countKey, this.moreKey, required this.hasMore, required this.onMore});

  final int shown;
  final int total;
  final Key? countKey;
  final Key? moreKey;
  final bool hasMore;

  /// Null while a page is loading.
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Text('แสดง $shown จาก $total', key: countKey, style: Theme.of(context).textTheme.bodySmall),
          if (hasMore) ...[
            const SizedBox(height: 8),
            OutlinedButton(key: moreKey, onPressed: onMore, child: const Text('โหลดเพิ่ม')),
          ],
        ]),
      );
}

/// One message of a support conversation. [mine] is the side of the person looking at the screen.
class MessageBubble extends StatelessWidget {
  const MessageBubble({super.key, required this.author, required this.body, required this.mine});

  final String author;
  final String body;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(SabaiRadius.field),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(author, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(body),
        ]),
      ),
    );
  }
}
