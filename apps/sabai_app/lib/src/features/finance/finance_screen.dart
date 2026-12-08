import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/errors/api_error.dart';
import '../../core/util/dates.dart';
import '../../core/util/format.dart';
import '../../data/models/finance_models.dart';
import '../../state/app_state.dart';
import '../../state/finance_controller.dart';
import '../staff/staff_queues_screen.dart' show WorkQueueView;
import 'legal_entity_form.dart';
import 'open_tax_document.dart';

/// Finance work for Refund Officers, Finance Managers and the CFO. A tab appears only for what /me allows; every row
/// shows only the actions the server computed for this person (approval limit, never one's own refund, a batch's
/// creator or reviewer never approves it). Every money action asks for confirmation first.
class FinanceScreen extends StatelessWidget {
  const FinanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AppState>().account;
    final tabs = <(String, String, Widget)>[
      if (account.canViewRefundQueue) ('refunds', 'คำขอคืนเงิน', const _RefundsTab()),
      if (account.canViewSettlements) ('settlements', 'รอบจ่ายพาร์ตเนอร์', const _SettlementsTab()),
      if (account.canManageLegalEntities) ('entity', 'นิติบุคคล Sabai', const LegalEntityForm()),
    ];
    if (tabs.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('การเงิน')), body: const Center(child: Text('บัญชีนี้ไม่มีงานการเงิน', key: Key('noFinance'))));
    }
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('การเงิน'),
          bottom: TabBar(tabs: [for (final t in tabs) Tab(key: Key('ftab-${t.$1}'), text: t.$2)]),
        ),
        body: TabBarView(children: [for (final t in tabs) t.$3]),
      ),
    );
  }
}

String _baht(String amount) => formatBaht(parseAmount(amount)); // display only: amounts come from the server

const _refundFilters = [('UNDER_REVIEW', 'รออนุมัติ'), ('', 'ทั้งหมด'), ('APPROVED', 'อนุมัติแล้ว'), ('PROCESSING', 'กำลังโอน'), ('COMPLETED', 'คืนแล้ว'), ('REJECTED', 'ปฏิเสธ')];
const _settlementFilters = [('', 'ทั้งหมด'), ('CALCULATED', 'รอตรวจ'), ('UNDER_REVIEW', 'รออนุมัติ'), ('APPROVED', 'รอโอน'), ('PAID', 'โอนแล้ว'), ('FAILED', 'โอนไม่สำเร็จ')];

const _refundStatusTh = {
  'REQUESTED': 'ส่งคำขอแล้ว', 'UNDER_REVIEW': 'รออนุมัติ', 'APPROVED': 'อนุมัติแล้ว', 'REJECTED': 'ปฏิเสธ',
  'PROCESSING': 'กำลังโอนคืน', 'COMPLETED': 'คืนเงินแล้ว', 'FAILED': 'ไม่สำเร็จ',
};
const _settlementStatusTh = {
  'PENDING': 'รอคำนวณ', 'CALCULATED': 'รอตรวจ', 'UNDER_REVIEW': 'รออนุมัติ', 'APPROVED': 'อนุมัติแล้ว รอโอน', 'ON_HOLD': 'พักไว้',
  'PAYOUT_PROCESSING': 'กำลังโอน', 'PAID': 'โอนแล้ว', 'FAILED': 'โอนไม่สำเร็จ',
};

/// Asks before any money action and reports the outcome; the list reloads from the server afterwards.
Future<void> _confirmThen(
  BuildContext context, {
  required String title,
  required String detail,
  required String confirmLabel,
  required bool destructive,
  required Future<String> Function(String reason) run,
  bool askReason = false,
}) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => _ConfirmDialog(title: title, detail: detail, confirmLabel: confirmLabel, destructive: destructive, askReason: askReason),
  );
  if (reason == null || !context.mounted) return; // cancelled: nothing is sent
  final messenger = ScaffoldMessenger.of(context);
  try {
    messenger.showSnackBar(SnackBar(content: Text(await run(reason))));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('ทำรายการไม่สำเร็จ: ${describeApiErrorTh(e)}')));
  }
}

/// Pops with the (trimmed) reason on confirm, or null on cancel.
class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({required this.title, required this.detail, required this.confirmLabel, required this.destructive, required this.askReason});

  final String title;
  final String detail;
  final String confirmLabel;
  final bool destructive;
  final bool askReason;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.detail),
        if (widget.askReason)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(
              key: const Key('financeReason'),
              controller: _reason,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'เหตุผล (บันทึกในประวัติตรวจสอบ)'),
            ),
          ),
      ]),
      actions: [
        TextButton(key: const Key('financeCancel'), onPressed: () => Navigator.pop(context), child: const Text('ยกเลิก')),
        FilledButton(
          key: const Key('financeConfirm'),
          style: widget.destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
          onPressed: () => Navigator.pop(context, _reason.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

String _refundOutcomeTh(String status) => switch (status) {
      'COMPLETED' => 'คืนเงินสำเร็จแล้ว',
      'PROCESSING' => 'ส่งคำขอคืนเงินแล้ว รอผลจากผู้ให้บริการชำระเงิน',
      'APPROVED' => 'อนุมัติแล้ว',
      'REJECTED' => 'ปฏิเสธคำขอคืนเงินแล้ว',
      'UNDER_REVIEW' => 'บันทึกการอนุมัติแล้ว ต้องมีผู้อนุมัติอีกคน',
      _ => 'สถานะ: $status',
    };

class _RefundsTab extends StatefulWidget {
  const _RefundsTab();

  @override
  State<_RefundsTab> createState() => _RefundsTabState();
}

class _RefundsTabState extends State<_RefundsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<FinanceController>().loadRefunds(status: 'UNDER_REVIEW');
    });
  }

  Future<void> _act(FinanceRefund r, String action) {
    final c = context.read<FinanceController>();
    final amount = _baht(r.amount);
    final (title, detail, label, destructive) = switch (action) {
      'approve' => ('อนุมัติคืนเงิน?', 'คืนเงิน $amount ให้การจอง ${r.bookingCode} ระบบจะส่งคำขอไปยังผู้ให้บริการชำระเงินทันที', 'อนุมัติและคืนเงิน', false),
      'reject' => ('ปฏิเสธคำขอคืนเงิน?', 'ปฏิเสธคำขอคืนเงิน $amount ของการจอง ${r.bookingCode}', 'ปฏิเสธ', true),
      _ => ('คืนเงินอีกครั้ง?', 'ส่งคำขอคืนเงิน $amount ไปยังผู้ให้บริการชำระเงินอีกครั้ง ตรวจสอบสาเหตุที่ล้มเหลวครั้งก่อนแล้วก่อนยืนยัน', 'ยืนยันคืนเงิน', false),
    };
    return _confirmThen(context,
        title: title,
        detail: '$detail\nระบบจะบันทึกชื่อผู้ทำรายการ',
        confirmLabel: label,
        destructive: destructive,
        askReason: action != 'execute',
        run: (reason) async => _refundOutcomeTh(await c.refundAction(r.id, action, reason: reason)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<FinanceController>();
    final limit = c.approvalLimit;
    return WorkQueueView<FinanceRefund>(
      name: 'refunds',
      state: c.refunds,
      filters: _refundFilters,
      onFilter: (s) => c.loadRefunds(status: s),
      onRefresh: () => c.loadRefunds(),
      onMore: () => c.loadRefunds(more: true),
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            limit == null ? 'ดูได้อย่างเดียว (ไม่มีสิทธิ์อนุมัติ)' : (limit.isEmpty ? 'วงเงินอนุมัติของคุณ: ไม่จำกัด' : 'วงเงินอนุมัติของคุณ: ไม่เกิน ${_baht(limit)}'),
            key: const Key('approvalLimit'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
      itemBuilder: (context, r) {
        final busy = c.busyId != null;
        return Card(
          key: Key('refund-${r.id}'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${_baht(r.amount)} · ${r.bookingCode}', style: Theme.of(context).textTheme.titleMedium)),
                if (r.riskFlag) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.warning_amber_rounded, color: Colors.orange, semanticLabel: 'มีความเสี่ยง')),
                Chip(label: Text(_refundStatusTh[r.status] ?? r.status, key: Key('refund-${r.id}-status'))),
              ]),
              Text('เหตุผล: ${r.reasonCode}${r.reasonText.isEmpty ? '' : ' — ${r.reasonText}'}'),
              Text('ผู้ขอ: ${r.requestedByEmail.isEmpty ? 'ระบบ' : r.requestedByEmail} · ${formatDate(r.createdAt)}', style: Theme.of(context).textTheme.bodySmall),
              if (r.pspStatus == 'FAILED') Text('ผู้ให้บริการชำระเงินแจ้งว่าคืนเงินไม่สำเร็จ', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              if (r.actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, children: [
                    for (final a in r.actions)
                      a == 'reject'
                          ? OutlinedButton(key: Key('refund-${r.id}-reject'), onPressed: busy ? null : () => _act(r, a), child: const Text('ปฏิเสธ'))
                          : FilledButton(
                              key: Key('refund-${r.id}-$a'),
                              onPressed: busy ? null : () => _act(r, a),
                              child: Text(a == 'approve' ? 'อนุมัติ' : 'คืนเงินอีกครั้ง'),
                            ),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }
}

class _SettlementsTab extends StatefulWidget {
  const _SettlementsTab();

  @override
  State<_SettlementsTab> createState() => _SettlementsTabState();
}

class _SettlementsTabState extends State<_SettlementsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<FinanceController>().loadSettlements(status: '');
    });
  }

  Future<void> _act(FinanceSettlement s, String action) {
    final c = context.read<FinanceController>();
    final net = _baht(s.netAmount);
    final (title, detail, label, done) = switch (action) {
      'review' => ('ยืนยันว่าตรวจแล้ว?', 'รอบ ${s.periodFrom} – ${s.periodTo} ของ ${s.partnerName} ยอดสุทธิ $net ผู้อนุมัติต้องเป็นคนละคนกับคุณ', 'ตรวจแล้ว', 'บันทึกการตรวจแล้ว'),
      'approve' => ('อนุมัติรอบจ่าย?', 'อนุมัติยอดสุทธิ $net ให้ ${s.partnerName}', 'อนุมัติ', 'อนุมัติแล้ว'),
      'commission_invoice' => (
          'ออกใบกำกับภาษีค่าคอมมิชชัน?',
          'Sabai ออกใบกำกับภาษีค่าคอมมิชชัน ${_baht(s.commissionTotal)} (รวม VAT) ให้ ${s.partnerName} ออกแล้วแก้ไขหรือลบไม่ได้',
          'ออกใบกำกับภาษี',
          'ออกใบกำกับภาษีแล้ว'
        ),
      _ => ('โอนเงินให้พาร์ตเนอร์?', 'โอน $net เข้าบัญชีที่ยืนยันแล้วของ ${s.partnerName}', 'โอนเงิน', 'ส่งคำสั่งโอนแล้ว'),
    };
    return _confirmThen(context,
        title: title,
        detail: '$detail\nระบบจะบันทึกชื่อผู้ทำรายการ',
        confirmLabel: label,
        destructive: false,
        run: (_) async {
          await c.settlementAction(s.id, action);
          return done;
        });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<FinanceController>();
    return WorkQueueView<FinanceSettlement>(
      name: 'settlements',
      state: c.settlements,
      filters: _settlementFilters,
      onFilter: (st) => c.loadSettlements(status: st),
      onRefresh: () => c.loadSettlements(),
      onMore: () => c.loadSettlements(more: true),
      itemBuilder: (context, s) {
        final busy = c.busyId != null;
        final small = Theme.of(context).textTheme.bodySmall;
        final canManageEntities = context.read<AppState>().account.canManageLegalEntities;
        return Card(
          key: Key('settlement-${s.id}'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(s.partnerName, style: Theme.of(context).textTheme.titleMedium)),
                Chip(label: Text(_settlementStatusTh[s.status] ?? s.status, key: Key('settlement-${s.id}-status'))),
              ]),
              Text('รอบ ${s.periodFrom} – ${s.periodTo}', style: small),
              Text('ยอดขาย ${_baht(s.grossSales)} − ค่าคอมมิชชัน ${_baht(s.commissionTotal)} − ค่าธรรมเนียม ${_baht(s.feesTotal)} − คืนเงิน ${_baht(s.refundsTotal)}', style: small),
              Text('ยอดสุทธิ ${_baht(s.netAmount)}', key: Key('settlement-${s.id}-net'), style: Theme.of(context).textTheme.titleSmall),
              if (s.onHoldReason != null) Text('พักไว้: ${s.onHoldReason}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              if (s.commissionInvoiceNo != null)
                Text('ใบกำกับภาษีค่าคอมมิชชัน ${s.commissionInvoiceNo}', key: Key('settlement-${s.id}-invoice'), style: small),
              if (s.commissionInvoiceId != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('settlement-${s.id}-print'),
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const Text('เปิดใบกำกับภาษี'),
                    onPressed: () => openTaxDocument(context, () => c.taxDocumentPrintLink(s.commissionInvoiceId!)),
                  ),
                ),
              if (canManageEntities)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('settlement-${s.id}-entity'),
                    icon: const Icon(Icons.business_outlined, size: 18),
                    label: const Text('ข้อมูลนิติบุคคลของร้าน'),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: Text('นิติบุคคล: ${s.partnerName}')),
                        body: LegalEntityForm(partnerId: s.partnerId),
                      ),
                    )),
                  ),
                ),
              if (s.actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, children: [
                    for (final a in s.actions)
                      FilledButton(
                        key: Key('settlement-${s.id}-$a'),
                        onPressed: busy ? null : () => _act(s, a),
                        child: Text(switch (a) {
                          'review' => 'ตรวจแล้ว',
                          'approve' => 'อนุมัติ',
                          'commission_invoice' => 'ออกใบกำกับภาษี',
                          _ => 'โอนเงิน'
                        }),
                      ),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }
}
