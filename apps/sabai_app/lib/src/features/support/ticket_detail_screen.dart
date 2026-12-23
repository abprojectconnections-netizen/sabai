import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/sabai_ui.dart';
import '../../data/models/support_models.dart';
import '../../state/tickets_controller.dart';

/// One support request and its conversation. Staff replies appear as "เจ้าหน้าที่" without a name, because the server does not
/// reveal who wrote them.
class TicketDetailScreen extends StatefulWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  State<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<TicketDetailScreen> {
  final _reply = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TicketsController>().openDetail(widget.ticketId);
    });
  }

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    final c = context.read<TicketsController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sending = true);
    final ok = await c.reply(widget.ticketId, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      _reply.clear();
    } else {
      messenger.showSnackBar(SnackBar(content: Text(c.actionError ?? 'ส่งไม่สำเร็จ')));
    }
  }

  Future<void> _close() async {
    final c = context.read<TicketsController>();
    final messenger = ScaffoldMessenger.of(context);
    final sure = await confirmDialog(
      context,
      title: 'ปิดคำขอนี้?',
      message: 'เมื่อปิดแล้วจะตอบเพิ่มไม่ได้ หากยังมีปัญหาต้องเปิดคำขอใหม่',
      confirmLabel: 'ปิดคำขอ',
      confirmKey: const Key('confirmCloseTicket'),
      destructive: true,
    );
    if (!sure) return;
    final ok = await c.close(widget.ticketId);
    messenger.showSnackBar(SnackBar(content: Text(ok ? 'ปิดคำขอแล้ว' : (c.actionError ?? 'ทำรายการไม่สำเร็จ'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TicketsController>();
    final d = c.detail;
    Widget body;
    if (d == null) {
      body = c.detailError != null
          ? ErrorState(message: c.detailError!, messageKey: const Key('ticketDetailError'), onRetry: () => c.openDetail(widget.ticketId))
          : const LoadingState();
    } else {
      final t = d.ticket;
      body = Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(t.subject, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  [ticketCategoryLabelTh(t.category), if (t.bookingCode.isNotEmpty) 'การจอง ${t.bookingCode}', ticketDate(t.createdAt)].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusChip(ticketStatusLabelTh(t.status), key: const Key('ticketStatus'), tone: statusTone(t.status)),
                ),
                const SizedBox(height: 8),
                Text(d.description, key: const Key('ticketDescription')),
                const Divider(height: 32),
                if (d.messages.isEmpty) const Text('ยังไม่มีข้อความตอบกลับ', key: Key('noMessages')),
                for (final m in d.messages)
                  MessageBubble(key: Key('msg-${m.id}'), author: m.fromStaff ? 'เจ้าหน้าที่' : 'คุณ', body: m.body, mine: !m.fromStaff),
              ],
            ),
          ),
          if (t.isClosed)
            const Padding(
              padding: EdgeInsets.all(SabaiSpace.page),
              child: NoticeCard('คำขอนี้ปิดแล้ว หากยังมีปัญหาให้แจ้งใหม่', textKey: Key('ticketClosedNote')),
            )
          else
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  children: [
                    ReplyBar(
                      fieldKey: const Key('replyField'),
                      sendKey: const Key('sendReply'),
                      controller: _reply,
                      label: 'ตอบกลับ',
                      onSend: _sending ? null : _send,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(key: const Key('closeTicketButton'), onPressed: _close, child: const Text('ปิดคำขอนี้')),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('รายละเอียดคำขอ')),
      body: ContentWidth(child: body),
    );
  }
}
