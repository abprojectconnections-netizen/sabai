import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/errors/api_error.dart';
import '../../data/models/admin_models.dart';
import '../../state/admin_controller.dart';
import '../../state/app_state.dart';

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

  /// Asks first (money moves), then pays the refund out again and tells the outcome. Never retried automatically.
  Future<void> _retry(Map<String, dynamic> item) async {
    final id = (item['refund_id'] ?? '').toString();
    final amount = (item['amount'] ?? '').toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('คืนเงินอีกครั้ง?'),
        content: Text('ส่งคำขอคืนเงิน ฿$amount ไปยังผู้ให้บริการชำระเงินอีกครั้ง (รายการคืนเงิน $id)\n'
            'ตรวจสอบสาเหตุที่ล้มเหลวครั้งก่อนแล้วก่อนยืนยัน ระบบจะบันทึกชื่อผู้ทำรายการ'),
        actions: [
          TextButton(key: const Key('retryCancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
          FilledButton(key: const Key('retryConfirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('ยืนยันคืนเงิน')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final status = await context.read<AdminController>().retryRefund(id);
      messenger.showSnackBar(SnackBar(
          content: Text(status == 'COMPLETED' ? 'คืนเงินสำเร็จแล้ว' : 'ส่งคำขอคืนเงินแล้ว รอผลจากผู้ให้บริการชำระเงิน')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('คืนเงินไม่สำเร็จ: ${describeApiErrorTh(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AdminController>();
    final canRetry = context.watch<AppState>().account.canApproveRefunds;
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
              for (final a in sorted)
                _AlertCard(
                  alert: a,
                  // only failed refunds can be retried, and only by people who may approve refunds
                  onRetry: a.code == 'REFUND_FAILED_AWAITING_RETRY' && canRetry ? _retry : null,
                  busyId: c.retryingRefundId,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.alert, this.onRetry, this.busyId});

  final OpsAlert alert;
  final Future<void> Function(Map<String, dynamic> item)? onRetry;
  final String? busyId;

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
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      it.entries.map((e) => '${e.key}: ${e.value}').join('  ·  '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (onRetry != null)
                    TextButton(
                      key: Key('retry-${it['refund_id']}'),
                      onPressed: busyId == null ? () => onRetry!(it) : null,
                      child: Text(busyId == it['refund_id'] ? 'กำลังส่ง...' : 'คืนเงินอีกครั้ง'),
                    ),
                ],
              ),
            ),
          if (alert.count > alert.items.length)
            Text('แสดง ${alert.items.length} จาก ${alert.count} รายการ', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
