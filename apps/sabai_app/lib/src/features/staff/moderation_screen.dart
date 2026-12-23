import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/community_models.dart';
import '../../state/moderation_controller.dart';

/// Staff queue for reported community posts. Works on phones (one column, full width) and on desktop/tablet windows
/// (content centred in a readable column, actions on the same row as the post when there is room).
class ModerationScreen extends StatefulWidget {
  const ModerationScreen({super.key});

  @override
  State<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends State<ModerationScreen> {
  static const double _wide = 720;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ModerationController>().load();
    });
  }

  Future<void> _act(ReportedPost p, String action) async {
    final c = context.read<ModerationController>();
    final remove = action == 'remove';
    final note = await reasonDialog(
      context,
      title: remove ? 'ลบโพสต์นี้?' : 'ปัดตกรายงาน (คงโพสต์ไว้)?',
      message: remove
          ? 'โพสต์จะหายจากชุมชนของทุกคน การกระทำนี้ถูกบันทึกในประวัติตรวจสอบ'
          : 'โพสต์ยังแสดงอยู่ และรายงานทั้งหมดของโพสต์นี้จะถูกปิด',
      label: 'หมายเหตุ (ไม่บังคับ)',
      confirmLabel: remove ? 'ลบโพสต์' : 'ปัดตก',
      fieldKey: const Key('moderationNote'),
      confirmKey: const Key('confirmModeration'),
      maxLength: 200,
      destructive: remove,
    );
    if (note == null) return;
    final ok = await c.act(p.id, action, note: note);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? (remove ? 'ลบโพสต์แล้ว' : 'ปัดตกรายงานแล้ว') : (c.error ?? 'ดำเนินการไม่สำเร็จ'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ModerationController>();
    return Scaffold(
      appBar: AppBar(title: const Text('ตรวจสอบรายงานชุมชน')),
      body: c.loading && c.queue.isEmpty
          ? const LoadingState()
          : ContentWidth(
            child: RefreshIndicator(
              onRefresh: c.load,
              child: ListView(
                padding: const EdgeInsets.all(SabaiSpace.page),
                children: [
                  if (c.queue.isEmpty && c.error != null)
                    ErrorState(message: c.error!, messageKey: const Key('queueEmpty'), onRetry: c.load)
                  else if (c.queue.isEmpty)
                    const EmptyState(icon: Icons.verified_user_outlined, message: 'ไม่มีรายงานที่รอตรวจสอบ', messageKey: Key('queueEmpty')),
                  for (final p in c.queue) _ReportCard(post: p, onAct: (a) => _act(p, a)),
                ],
              ),
            ),
          ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.post, required this.onAct});

  final ReportedPost post;
  final ValueChanged<String> onAct;

  @override
  Widget build(BuildContext context) {
    final actions = [
      OutlinedButton(key: Key('dismiss-${post.id}'), onPressed: () => onAct('dismiss'), child: const Text('ปัดตก (คงโพสต์)')),
      FilledButton(
        key: Key('remove-${post.id}'),
        style: SabaiButtons.danger(context),
        onPressed: () => onAct('remove'),
        child: const Text('ลบโพสต์'),
      ),
    ];
    return Card(
      key: Key('report-${post.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= _ModerationScreenState._wide - 32;
          final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(post.body),
            const SizedBox(height: 8),
            Text('${post.authorName.isEmpty ? 'สมาชิก' : post.authorName} · ${formatDate(post.date)}', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              StatusChip('รายงาน ${post.reportCount} ครั้ง', tone: StatusTone.danger),
              for (final r in post.reasons) StatusChip(communityReportReasonTh(r)),
            ]),
          ]);
          if (wide) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              SizedBox(
                width: 180,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 8), child: a)]),
              ),
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            info,
            CardActions(children: actions),
          ]);
        }),
      ),
    );
  }
}
