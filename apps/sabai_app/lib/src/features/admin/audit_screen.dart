import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/admin_models.dart';
import '../../state/admin_controller.dart';

/// Read-only audit trail, newest first. Each row expands to show the before/after values the server recorded.
class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  final _filter = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AdminController>().loadAudit(action: '');
    });
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  static String _pretty(Map<String, dynamic>? m) => m == null ? '-' : const JsonEncoder.withIndent('  ').convert(m);

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    return Scaffold(
      appBar: AppBar(title: const Text('ประวัติตรวจสอบ')),
      body: ContentWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 12, SabaiSpace.page, 8),
            child: SearchField(
              fieldKey: const Key('auditActionField'),
              buttonKey: const Key('auditFilterButton'),
              controller: _filter,
              hint: 'กรองตามชื่อเหตุการณ์ เช่น user.status.changed',
              icon: Icons.filter_alt_outlined,
              tooltip: 'กรอง',
              onSearch: (v) => c.loadAudit(action: v),
            ),
          ),
          Expanded(child: _body(c)),
        ]),
      ),
    );
  }

  Widget _body(AdminController c) {
    if (c.auditLoading && c.audit.isEmpty) return const LoadingState();
    if (c.auditError != null && c.audit.isEmpty) {
      return ErrorState(message: c.auditError!, messageKey: const Key('auditError'), onRetry: () => c.loadAudit());
    }
    if (c.audit.isEmpty) {
      return const EmptyState(icon: Icons.fact_check_outlined, message: 'ไม่มีรายการในประวัติตรวจสอบ', messageKey: Key('auditEmpty'));
    }
    return RefreshIndicator(
      onRefresh: () => c.loadAudit(),
      child: ListView.builder(
        padding: const EdgeInsets.all(SabaiSpace.page),
        itemCount: c.audit.length + 1,
        itemBuilder: (context, i) {
          if (i == c.audit.length) {
            return ListFooter(
              shown: c.audit.length,
              total: c.auditTotal,
              countKey: const Key('auditCount'),
              moreKey: const Key('auditMore'),
              hasMore: c.hasMoreAudit,
              onMore: c.auditLoading ? null : c.loadMoreAudit,
            );
          }
          return _Row(entry: c.audit[i]);
        },
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.entry});

  final AuditEntry entry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ExpansionTile(
        key: Key('audit-${entry.id}'),
        title: Text(entry.action),
        subtitle: Text('${entry.actorEmail.isEmpty ? 'ระบบ' : entry.actorEmail} · ${formatDate(entry.createdAt)}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${entry.subjectType} ${entry.subjectId}'),
          const SizedBox(height: 8),
          Text('ก่อน', style: Theme.of(context).textTheme.titleSmall),
          SelectableText(_AuditScreenState._pretty(entry.before)),
          const SizedBox(height: 8),
          Text('หลัง', style: Theme.of(context).textTheme.titleSmall),
          SelectableText(_AuditScreenState._pretty(entry.after), key: Key('after-${entry.id}')),
        ],
      ),
    );
  }
}
