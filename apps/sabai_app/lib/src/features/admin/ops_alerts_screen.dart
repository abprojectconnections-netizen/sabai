import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/admin_models.dart';
import '../../state/admin_controller.dart';

/// Read-only list of operational problems that need a human (GET /admin/ops/alerts). Open alerts first, high severity
/// first; each shows the server's instruction and up to 20 rows (ids, amounts, times). Nothing here changes data.
class OpsAlertsScreen extends StatefulWidget {
  const OpsAlertsScreen({super.key});

  @override
  State<OpsAlertsScreen> createState() => _OpsAlertsScreenState();
}

class _OpsAlertsScreenState extends State<OpsAlertsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AdminController>().loadOpsAlerts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    final ops = c.ops;
    final sorted = ops == null
        ? const <OpsAlert>[]
        : ([...ops.alerts]..sort((a, b) {
            if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
            if (a.isHigh != b.isHigh) return a.isHigh ? -1 : 1;
            return b.count.compareTo(a.count);
          }));
    return Scaffold(
      appBar: AppBar(title: const Text('การแจ้งเตือนการปฏิบัติงาน')),
      body: RefreshIndicator(
        onRefresh: c.loadOpsAlerts,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (c.opsLoading && ops == null)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else if (c.opsError != null && ops == null)
              Text(c.opsError!, key: const Key('opsError'))
            else if (ops != null) ...[
              Text(
                ops.open == 0 ? 'ไม่มีเรื่องที่ต้องดำเนินการ' : 'มี ${ops.open} เรื่องที่ต้องดำเนินการ',
                key: const Key('opsSummary'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final a in sorted) _AlertCard(alert: a),
            ],
          ],
        ),
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.alert});

  final OpsAlert alert;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = !alert.isOpen ? scheme.outline : (alert.isHigh ? scheme.error : scheme.tertiary);
    final icon = !alert.isOpen ? Icons.check_circle_outline : (alert.isHigh ? Icons.error_outline : Icons.warning_amber_outlined);
    return Card(
      key: Key('ops-${alert.code}'),
      child: ExpansionTile(
        leading: Icon(icon, color: color, semanticLabel: alert.isOpen ? (alert.isHigh ? 'สำคัญมาก' : 'ควรตรวจสอบ') : 'ปกติ'),
        title: Text(alert.titleTh),
        subtitle: Text(alert.isOpen ? '${alert.count} รายการ' : 'ปกติ', key: Key('ops-${alert.code}-count')),
        enabled: alert.isOpen,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (alert.action.isNotEmpty) Text(alert.action),
          const SizedBox(height: 8),
          for (final it in alert.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText(
                it.entries.map((e) => '${e.key}: ${e.value}').join('  ·  '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (alert.count > alert.items.length)
            Text('แสดง ${alert.items.length} จาก ${alert.count} รายการ', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
