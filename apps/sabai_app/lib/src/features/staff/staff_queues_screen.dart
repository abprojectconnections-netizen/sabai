import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/util/format.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../data/models/staff_models.dart';
import '../../data/models/support_models.dart';
import '../../state/app_state.dart';
import '../../state/staff_queues_controller.dart';

/// Staff work queues. A tab appears only for the queues /me says this person may use (a Booking Officer sees bookings and
/// disputes, not partners); the server checks every call anyway and lists the allowed next statuses with each row.
class StaffQueuesScreen extends StatelessWidget {
  const StaffQueuesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AppState>().account;
    final tabs = <(String, String, Widget)>[
      if (account.canManageBookings) ('bookings', 'การจอง', const _BookingsTab()),
      if (account.canManageDisputes) ('disputes', 'ข้อพิพาท', const _DisputesTab()),
      if (account.canManageTickets) ('tickets', 'ตั๋วช่วยเหลือ', const _TicketsTab()),
      if (account.canReviewPartners) ('partners', 'พาร์ตเนอร์', const _PartnersTab()),
    ];
    if (tabs.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('คิวงานเจ้าหน้าที่')), body: const EmptyState(icon: Icons.assignment_outlined, message: 'บัญชีนี้ไม่มีคิวงานที่ใช้ได้', messageKey: Key('noQueues')));
    }
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('คิวงานเจ้าหน้าที่'),
          bottom: ModuleTabBar(keyPrefix: 'tab', tabs: [for (final t in tabs) (t.$1, t.$2)]),
        ),
        body: TabBarView(children: [for (final t in tabs) t.$3]),
      ),
    );
  }
}

const _bookingFilters = [('', 'ทั้งหมด'), ('PENDING', 'รอดำเนินการ'), ('CONFIRMED', 'ยืนยันแล้ว'), ('PAID', 'ชำระแล้ว'), ('CANCELLED', 'ยกเลิก')];
const _disputeFilters = [('', 'ทั้งหมด'), ('OPEN', 'เปิดอยู่'), ('IN_REVIEW', 'กำลังตรวจสอบ'), ('RESOLVED', 'แก้ไขแล้ว'), ('REJECTED', 'ปฏิเสธ')];
const _ticketFilters = [('', 'ทั้งหมด'), ('OPEN', 'รอเจ้าหน้าที่'), ('IN_PROGRESS', 'กำลังดำเนินการ'), ('RESOLVED', 'แก้ไขแล้ว'), ('CLOSED', 'ปิดแล้ว')];
const _partnerFilters = [('', 'ทั้งหมด'), ('PENDING', 'รอดำเนินการ'), ('APPROVED', 'อนุมัติแล้ว'), ('SUSPENDED', 'ถูกระงับ'), ('REJECTED', 'ปฏิเสธ')];

/// Shared frame of a work queue (staff and finance): optional header, status chips, then loading / error / empty / list
/// with "load more".
class WorkQueueView<T> extends StatelessWidget {
  const WorkQueueView({
    super.key,
    required this.name,
    required this.state,
    required this.filters,
    required this.onFilter,
    required this.onRefresh,
    required this.onMore,
    required this.itemBuilder,
    this.header,
  });

  final String name;
  final QueueState<T> state;
  final List<(String, String)> filters;
  final ValueChanged<String> onFilter;
  final Future<void> Function() onRefresh;
  final VoidCallback onMore;
  final Widget Function(BuildContext, T) itemBuilder;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (state.loading && state.items.isEmpty) {
      body = const LoadingState();
    } else if (state.error != null && state.items.isEmpty) {
      body = ErrorState(message: state.error!, messageKey: Key('$name-error'), onRetry: onRefresh);
    } else if (state.items.isEmpty) {
      body = EmptyState(icon: Icons.inbox_outlined, message: 'ไม่มีรายการในคิวนี้', messageKey: Key('$name-empty'));
    } else {
      body = RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 8, SabaiSpace.page, 24),
          itemCount: state.items.length + 1,
          itemBuilder: (context, i) {
            if (i == state.items.length) {
              return ListFooter(
                shown: state.items.length,
                total: state.total,
                countKey: Key('$name-count'),
                moreKey: Key('$name-more'),
                hasMore: state.hasMore,
                onMore: state.loading ? null : onMore,
              );
            }
            return itemBuilder(context, state.items[i]);
          },
        ),
      );
    }
    return ContentWidth(
      child: Column(children: [
        if (header != null) header!,
        if (filters.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 8, SabaiSpace.page, 0),
            child: FilterChips(keyPrefix: 'qf-$name', options: filters, selected: state.status, onSelected: onFilter),
          ),
        Expanded(child: body),
      ]),
    );
  }
}

/// Runs a status change after a confirmation (with an optional note) and reports the outcome in a snackbar.
Future<void> _confirmAndRun(
  BuildContext context, {
    required String title,
    required String detail,
    required bool destructive,
    required Future<bool> Function(String note) run,
  }) async {
    final c = context.read<StaffQueuesController>();
    // Taken before the awaits: after a successful change the row may leave a filtered list and unmount, but the message must still show.
    final messenger = ScaffoldMessenger.of(context);
    final note = await reasonDialog(
      context,
      title: title,
      message: detail,
      label: 'หมายเหตุ (ไม่บังคับ)',
      confirmLabel: 'ยืนยัน',
      fieldKey: const Key('statusNote'),
      confirmKey: const Key('confirmStatus'),
      maxLength: 300,
      destructive: destructive,
    );
    if (note == null) return;
    final ok = await run(note);
    messenger.showSnackBar(SnackBar(content: Text(ok ? 'ดำเนินการแล้ว' : (c.actionError ?? 'ดำเนินการไม่สำเร็จ'))));
  }

class _Actions extends StatelessWidget {
  const _Actions({required this.keyPrefix, required this.kind, required this.from, required this.next, required this.onChange, this.extra = const []});

  final String keyPrefix;
  final String kind;
  final String from;
  final List<String> next;
  final void Function(String to) onChange;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    return CardActions(children: [
      for (final to in next)
        isDestructiveStatus(to)
            ? OutlinedButton(
              key: Key('$keyPrefix-to-$to'),
              style: SabaiButtons.dangerOutlined(context),
              onPressed: () => onChange(to),
              child: Text(statusActionTh(kind, from, to)),
            )
            : FilledButton(key: Key('$keyPrefix-to-$to'), onPressed: () => onChange(to), child: Text(statusActionTh(kind, from, to))),
      ...extra,
    ]);
  }
}

class _BookingsTab extends StatefulWidget {
  const _BookingsTab();

  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<StaffQueuesController>().loadBookings(status: '', query: '');
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openDispute(QueueBooking b) async {
    final c = context.read<StaffQueuesController>();
    final r = await showDialog<(String, String)>(context: context, builder: (_) => _DisputeDialog(code: b.code));
    if (r == null || !mounted) return;
    final ok = await c.openDispute(b.id, r.$1, description: r.$2);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'เปิดข้อพิพาทแล้ว' : (c.actionError ?? 'ดำเนินการไม่สำเร็จ'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffQueuesController>();
    final canDispute = context.watch<AppState>().account.canManageDisputes;
    return WorkQueueView<QueueBooking>(
      name: 'bookings',
      state: c.bookings,
      filters: _bookingFilters,
      onFilter: (s) => c.loadBookings(status: s),
      onRefresh: () => c.loadBookings(),
      onMore: () => c.loadBookings(more: true),
      header: Padding(
        padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 12, SabaiSpace.page, 0),
        child: SearchField(
          fieldKey: const Key('bookingSearchField'),
          buttonKey: const Key('bookingSearchButton'),
          controller: _search,
          hint: 'ค้นหาจากรหัสการจอง',
          onSearch: (v) => c.loadBookings(query: v),
        ),
      ),
      itemBuilder: (context, b) => RecordCard(
        key: Key('bk-${b.id}'),
        title: '${b.code} · ${b.currency} ${b.total}',
        status: StatusChip(statusLabelTh(b.status), key: Key('bk-${b.id}-status'), tone: statusTone(b.status)),
        children: [
          Text('${b.customerEmail} · ${formatDate(b.createdAt)}', style: Theme.of(context).textTheme.bodySmall),
          if (b.nextStatuses.isEmpty && !canDispute)
            Text('ไม่มีการดำเนินการที่ทำได้', style: Theme.of(context).textTheme.bodySmall)
          else
            _Actions(
              keyPrefix: 'bk-${b.id}',
              kind: 'booking',
              from: b.status,
              next: b.nextStatuses,
              extra: [
                if (canDispute) OutlinedButton(key: Key('bk-${b.id}-dispute'), onPressed: () => _openDispute(b), child: const Text('เปิดข้อพิพาท')),
              ],
              onChange: (to) => _confirmAndRun(
                context,
                title: '${statusActionTh('booking', b.status, to)}?',
                detail: 'การจอง ${b.code} จะเปลี่ยนเป็น "${statusLabelTh(to)}" และถูกบันทึกในประวัติตรวจสอบ',
                destructive: isDestructiveStatus(to),
                run: (note) => c.changeBookingStatus(b.id, to, note: note),
              ),
            ),
        ],
      ),
    );
  }
}

class _DisputesTab extends StatefulWidget {
  const _DisputesTab();

  @override
  State<_DisputesTab> createState() => _DisputesTabState();
}

class _DisputesTabState extends State<_DisputesTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<StaffQueuesController>().loadDisputes(status: '');
    });
  }

  Future<void> _openRefund(QueueDispute d) async {
    final c = context.read<StaffQueuesController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmDialog(
      context,
      title: 'คืนเงินเต็มจำนวน ${d.bookingCode}?',
      message: 'ยอด ${formatBaht(parseAmount(d.bookingTotal))} คืนเข้าช่องทางที่ลูกค้าจ่ายมา\n'
          'คำขอนี้ต้องให้ผู้มีอำนาจอนุมัติก่อน และคุณจะอนุมัติเองไม่ได้ ลูกค้าจะได้รับแจ้งเมื่อคืนเงินสำเร็จ',
      confirmLabel: 'ส่งให้อนุมัติ',
      confirmKey: const Key('declineRefundOk'),
    );
    if (!ok) return;
    final done = await c.openPartnerDeclineRefund(d.id);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(done ? 'ส่งคำขอคืนเงิน ${formatBaht(parseAmount(c.lastDeclineRefund?.amount ?? d.bookingTotal))} ให้ผู้อนุมัติแล้ว' : (c.actionError ?? 'ทำรายการไม่สำเร็จ'),
          key: const Key('declineRefundResult')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffQueuesController>();
    final canRefund = context.watch<AppState>().account.canInitiatePartnerDeclineRefund;
    return WorkQueueView<QueueDispute>(
      name: 'disputes',
      state: c.disputes,
      filters: _disputeFilters,
      onFilter: (s) => c.loadDisputes(status: s),
      onRefresh: () => c.loadDisputes(),
      onMore: () => c.loadDisputes(more: true),
      header: Padding(
        padding: const EdgeInsets.fromLTRB(SabaiSpace.page, 8, SabaiSpace.page, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FilterChip(
            key: const Key('disputesPartnerDeclined'),
            label: const Text('เฉพาะที่ร้านแจ้งให้บริการไม่ได้'),
            selected: c.disputes.query == QueueDispute.partnerDeclined,
            onSelected: (on) => c.loadDisputes(reason: on ? QueueDispute.partnerDeclined : ''),
          ),
        ),
      ),
      itemBuilder: (context, d) => RecordCard(
        key: Key('ds-${d.id}'),
        title: '${d.bookingCode.isEmpty ? 'ไม่ทราบรหัสการจอง' : d.bookingCode} · ${d.isPartnerDeclined ? 'ร้านแจ้งให้บริการไม่ได้' : d.reason}',
        status: StatusChip(statusLabelTh(d.status), key: Key('ds-${d.id}-status'), tone: statusTone(d.status)),
        children: [
          if (d.partnerName.isNotEmpty || d.bookingTotal.isNotEmpty)
            Text(
              [
                if (d.partnerName.isNotEmpty) 'ร้าน ${d.partnerName}',
                if (d.bookingTotal.isNotEmpty) 'ยอด ${formatBaht(parseAmount(d.bookingTotal))}',
                if (d.bookingStatus.isNotEmpty) 'การจอง: ${statusLabelTh(d.bookingStatus)}',
              ].join(' · '),
              key: Key('ds-${d.id}-booking'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (d.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(d.description)),
          if (d.isPartnerDeclined && d.bookingStatus == 'PAID')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('ลูกค้าชำระแล้วและยังไม่ได้คืนเงิน: ติดต่อลูกค้าเพื่อเลื่อนวัน หรือดำเนินการคืนเงินตามขั้นตอน',
                  key: Key('ds-${d.id}-hint'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (d.isPartnerDeclined && d.hasOpenRefund)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('ส่งคำขอคืนเงินเต็มจำนวนแล้ว: ${statusLabelTh(d.refundStatus)}', key: Key('ds-${d.id}-refund-status')),
            ),
          Text('เปิดโดย ${d.openedBy} · ${formatDate(d.createdAt)}', style: Theme.of(context).textTheme.bodySmall),
          if (d.nextStatuses.isNotEmpty || (canRefund && d.canOpenPartnerDeclineRefund))
            _Actions(
              keyPrefix: 'ds-${d.id}',
              kind: 'dispute',
              from: d.status,
              next: d.nextStatuses,
              extra: [
                if (canRefund && d.canOpenPartnerDeclineRefund)
                  OutlinedButton(key: Key('ds-${d.id}-refund'), onPressed: () => _openRefund(d), child: const Text('คืนเงินเต็มจำนวน')),
              ],
              onChange: (to) => _confirmAndRun(
                context,
                title: '${statusActionTh('dispute', d.status, to)}?',
                detail: 'ข้อพิพาทของ ${d.bookingCode} จะเปลี่ยนเป็น "${statusLabelTh(to)}" และถูกบันทึกในประวัติตรวจสอบ',
                destructive: isDestructiveStatus(to),
                run: (note) => c.changeDisputeStatus(d.id, to, note: note),
              ),
            ),
        ],
      ),
    );
  }
}

class _PartnersTab extends StatefulWidget {
  const _PartnersTab();

  @override
  State<_PartnersTab> createState() => _PartnersTabState();
}

class _PartnersTabState extends State<_PartnersTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<StaffQueuesController>().loadPartners(status: '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffQueuesController>();
    return WorkQueueView<QueuePartner>(
      name: 'partners',
      state: c.partners,
      filters: _partnerFilters,
      onFilter: (s) => c.loadPartners(status: s),
      onRefresh: () => c.loadPartners(),
      onMore: () => c.loadPartners(more: true),
      itemBuilder: (context, p) => RecordCard(
        key: Key('pt-${p.id}'),
        title: p.legalName,
        status: StatusChip(statusLabelTh(p.status), key: Key('pt-${p.id}-status'), tone: statusTone(p.status)),
        children: [
          Text('เจ้าของ ${p.ownerEmail} · สมัครเมื่อ ${formatDate(p.createdAt)}', style: Theme.of(context).textTheme.bodySmall),
          Row(children: [
            Expanded(
              child: Text('ความเสี่ยง: ${_riskTh[p.riskLevel] ?? p.riskLevel}',
                  key: Key('pt-${p.id}-risk'),
                  style: p.riskLevel == 'HIGH' ? TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold) : null),
            ),
            TextButton(
              key: Key('pt-${p.id}-riskEdit'),
              onPressed: () => _changeRisk(context, p),
              child: const Text('เปลี่ยนระดับ'),
            ),
          ]),
          if (p.nextStatuses.isNotEmpty)
            _Actions(
              keyPrefix: 'pt-${p.id}',
              kind: 'partner',
              from: p.status,
              next: p.nextStatuses,
              onChange: (to) => _confirmAndRun(
                context,
                title: '${statusActionTh('partner', p.status, to)}?',
                detail: '${p.legalName} จะเปลี่ยนเป็น "${statusLabelTh(to)}" และถูกบันทึกในประวัติตรวจสอบ',
                destructive: isDestructiveStatus(to),
                run: (note) => c.changePartnerStatus(p.id, to, note: note),
              ),
            ),
        ],
      ),
    );
  }
}

const _riskTh = {'LOW': 'ต่ำ', 'MEDIUM': 'ปานกลาง', 'HIGH': 'สูง'};

/// Owner decision 2026-12-08: staff decide a partner's risk level by judgement and must say why (audited).
Future<void> _changeRisk(BuildContext context, QueuePartner p) async {
  final c = context.read<StaffQueuesController>();
  final messenger = ScaffoldMessenger.of(context);
  final picked = await showDialog<(String, String)>(context: context, builder: (_) => _RiskDialog(partner: p));
  if (picked == null) return;
  final ok = await c.setPartnerRiskLevel(p.id, picked.$1, picked.$2);
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(ok ? 'บันทึกระดับความเสี่ยงแล้ว' : (c.actionError ?? 'ดำเนินการไม่สำเร็จ'))));
}

class _RiskDialog extends StatefulWidget {
  const _RiskDialog({required this.partner});

  final QueuePartner partner;

  @override
  State<_RiskDialog> createState() => _RiskDialogState();
}

class _RiskDialogState extends State<_RiskDialog> {
  final _reason = TextEditingController();
  late String _level = widget.partner.riskLevel;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _reason.text.trim().length >= 3 && _level != widget.partner.riskLevel;
    return AlertDialog(
      title: Text('ระดับความเสี่ยงของ ${widget.partner.legalName}'),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('ร้านความเสี่ยงสูง: คำขอคืนเงินของร้านนี้ต้องให้คนอนุมัติเสมอ การเปลี่ยนจะถูกบันทึกพร้อมชื่อคุณและเหตุผล'),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          key: const Key('riskLevel'),
          showSelectedIcon: false,
          segments: [for (final l in const ['LOW', 'MEDIUM', 'HIGH']) ButtonSegment(value: l, label: Text(_riskTh[l]!, key: Key('risk-$l')))],
          selected: {_level},
          onSelectionChanged: (s) => setState(() => _level = s.first),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('riskReason'),
          controller: _reason,
          maxLength: 255,
          decoration: const InputDecoration(labelText: 'เหตุผล (จำเป็น)'),
          onChanged: (_) => setState(() {}),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('ยกเลิก')),
        FilledButton(
          key: const Key('riskConfirm'),
          onPressed: ready ? () => Navigator.pop(context, (_level, _reason.text.trim())) : null,
          child: const Text('บันทึก'),
        ),
      ],
    );
  }
}

/// Opens a dispute on a booking: the reason is required (max 100 characters), the description is optional.
class _DisputeDialog extends StatefulWidget {
  const _DisputeDialog({required this.code});

  final String code;

  @override
  State<_DisputeDialog> createState() => _DisputeDialogState();
}

class _DisputeDialogState extends State<_DisputeDialog> {
  final _reason = TextEditingController();
  final _description = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final r = _reason.text.trim();
    if (r.isEmpty) {
      setState(() => _error = 'กรุณาระบุเหตุผล');
      return;
    }
    Navigator.of(context).pop((r, _description.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('เปิดข้อพิพาท ${widget.code}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('disputeReason'), controller: _reason, maxLength: 100, decoration: InputDecoration(labelText: 'เหตุผล (จำเป็น)', errorText: _error)),
          const SizedBox(height: 8),
          TextField(key: const Key('disputeDescription'), controller: _description, maxLines: 3, decoration: const InputDecoration(labelText: 'รายละเอียด (ไม่บังคับ)')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('ยกเลิก')),
        FilledButton(key: const Key('confirmDispute'), onPressed: _submit, child: const Text('เปิดข้อพิพาท')),
      ],
    );
  }
}

class _TicketsTab extends StatefulWidget {
  const _TicketsTab();

  @override
  State<_TicketsTab> createState() => _TicketsTabState();
}

class _TicketsTabState extends State<_TicketsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<StaffQueuesController>().loadTickets(status: '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffQueuesController>();
    return WorkQueueView<QueueTicket>(
      name: 'tickets',
      state: c.tickets,
      filters: _ticketFilters,
      onFilter: (s) => c.loadTickets(status: s),
      onRefresh: () => c.loadTickets(),
      onMore: () => c.loadTickets(more: true),
      itemBuilder: (context, t) => RecordCard(
        key: Key('tk-${t.id}'),
        title: t.subject,
        status: StatusChip(statusLabelTh(t.status), key: Key('tk-${t.id}-status'), tone: statusTone(t.status)),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StaffTicketScreen(ticketId: t.id))),
        children: [
          Text(
            [
              ticketCategoryLabelTh(t.category),
              t.customerEmail,
              if (t.bookingCode.isNotEmpty) 'การจอง ${t.bookingCode}',
              formatDate(t.createdAt),
              if (t.messageCount > 0) '${t.messageCount} ข้อความ',
            ].where((x) => x.isNotEmpty).join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// One ticket for staff: the customer's description, the conversation, a reply box and the status changes the server allows.
/// Customers see staff replies as "เจ้าหน้าที่" without a name.
class StaffTicketScreen extends StatefulWidget {
  const StaffTicketScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  State<StaffTicketScreen> createState() => _StaffTicketScreenState();
}

class _StaffTicketScreenState extends State<StaffTicketScreen> {
  final _reply = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<StaffQueuesController>().openTicket(widget.ticketId);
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
    final c = context.read<StaffQueuesController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sending = true);
    final ok = await c.replyToTicket(widget.ticketId, text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      _reply.clear();
    } else {
      messenger.showSnackBar(SnackBar(content: Text(c.actionError ?? 'ส่งไม่สำเร็จ')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<StaffQueuesController>();
    final d = c.ticketDetail;
    Widget body;
    if (d == null) {
      body = c.ticketDetailError != null
          ? ErrorState(message: c.ticketDetailError!, messageKey: const Key('staffTicketError'), onRetry: () => c.openTicket(widget.ticketId))
          : const LoadingState();
    } else {
      final t = d.ticket;
      body = Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text(t.subject, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              [ticketCategoryLabelTh(t.category), t.customerEmail, if (t.bookingCode.isNotEmpty) 'การจอง ${t.bookingCode}', formatDate(t.createdAt)].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: StatusChip(statusLabelTh(t.status), key: const Key('staffTicketStatus'), tone: statusTone(t.status)),
            ),
            const SizedBox(height: 8),
            Text(d.description, key: const Key('staffTicketDescription')),
            if (t.nextStatuses.isNotEmpty)
              _Actions(
                keyPrefix: 'tkd',
                kind: 'ticket',
                from: t.status,
                next: t.nextStatuses,
                onChange: (to) => _confirmAndRun(
                  context,
                  title: '${statusActionTh('ticket', t.status, to)}?',
                  detail: 'คำขอนี้จะเปลี่ยนเป็น "${statusLabelTh(to)}" และถูกบันทึกในประวัติตรวจสอบ${to == 'CLOSED' ? ' ลูกค้าจะตอบเพิ่มไม่ได้อีก' : ''}',
                  destructive: isDestructiveStatus(to),
                  run: (note) => c.changeTicketStatus(widget.ticketId, to, note: note),
                ),
              ),
            const Divider(height: 32),
            if (d.messages.isEmpty) const Text('ยังไม่มีข้อความ', key: Key('staffNoMessages')),
            for (final m in d.messages)
              MessageBubble(key: Key('smsg-${m.id}'), author: m.fromStaff ? 'เจ้าหน้าที่' : 'ลูกค้า', body: m.body, mine: m.fromStaff),
          ]),
        ),
        if (t.status == 'CLOSED')
          const Padding(
            padding: EdgeInsets.all(SabaiSpace.page),
            child: NoticeCard('คำขอนี้ปิดแล้ว ตอบเพิ่มไม่ได้', textKey: Key('staffTicketClosedNote')),
          )
        else
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ReplyBar(
                fieldKey: const Key('staffReplyField'),
                sendKey: const Key('staffSendReply'),
                controller: _reply,
                label: 'ตอบลูกค้า',
                onSend: _sending ? null : _send,
              ),
            ),
          ),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('คำขอความช่วยเหลือ')),
      body: ContentWidth(child: body),
    );
  }
}
