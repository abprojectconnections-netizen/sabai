import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/util/format.dart';
import '../../data/models/partner_models.dart';
import '../../state/partner_controller.dart';
import '../staff/staff_queues_screen.dart' show WorkQueueView;

/// The partner portal: a partner's own products, bookings and settlements. Tabs follow what the server says this
/// person may see of the selected partner (owner: all; partner admin: products and bookings; partner finance:
/// settlements). Owner and partner admin can open a product to change capacity and price per day.
class PartnerScreen extends StatefulWidget {
  const PartnerScreen({super.key});

  @override
  State<PartnerScreen> createState() => _PartnerScreenState();
}

class _PartnerScreenState extends State<PartnerScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<PartnerController>().loadMemberships();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PartnerController>();
    final m = c.selected;
    Widget? body;
    if (c.loadingMemberships && !c.membershipsLoaded) body = const Center(child: CircularProgressIndicator());
    if (c.membershipsError != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(c.membershipsError!, key: const Key('partnerError')),
          TextButton(onPressed: c.loadMemberships, child: const Text('ลองใหม่')),
        ]),
      );
    } else if (c.membershipsLoaded && m == null) {
      body = const Center(child: Text('บัญชีนี้ยังไม่ได้ผูกกับร้านพาร์ตเนอร์ใด ติดต่อเจ้าของร้านหรือทีมงาน Sabai', key: Key('noPartner'), textAlign: TextAlign.center));
    }
    if (body != null || m == null) {
      return Scaffold(appBar: AppBar(title: const Text('ร้านของฉัน')), body: body ?? const SizedBox.shrink());
    }
    final tabs = <(String, String, Widget)>[
      if (m.canManage) ('products', 'สินค้า', _ProductsTab(key: ValueKey('p-${m.partnerId}'))),
      if (m.canManage) ('bookings', 'การจอง', _BookingsTab(key: ValueKey('b-${m.partnerId}'))),
      if (m.canFinance) ('settlements', 'รอบจ่าย', _SettlementsTab(key: ValueKey('s-${m.partnerId}'))),
    ];
    return DefaultTabController(
      key: ValueKey(m.partnerId),
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('ร้านของฉัน'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(96),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Expanded(
                    child: c.memberships.length > 1
                        ? DropdownButton<String>(
                            key: const Key('partnerPicker'),
                            isExpanded: true,
                            value: m.partnerId,
                            items: [for (final x in c.memberships) DropdownMenuItem(value: x.partnerId, child: Text(x.legalName, overflow: TextOverflow.ellipsis))],
                            onChanged: (v) {
                              if (v != null) c.select(v);
                            },
                          )
                        : Text(m.legalName, key: const Key('partnerName'), overflow: TextOverflow.ellipsis),
                  ),
                  Chip(label: Text(m.roleTh, key: const Key('partnerRole'))),
                ]),
              ),
              TabBar(tabs: [for (final t in tabs) Tab(key: Key('ptab-${t.$1}'), text: t.$2)]),
            ]),
          ),
        ),
        body: tabs.isEmpty
            ? const Center(child: Text('บทบาทนี้ยังไม่มีข้อมูลให้ดู', key: Key('partnerNothing')))
            : TabBarView(children: [for (final t in tabs) t.$3]),
      ),
    );
  }
}

String _baht(String amount) => formatBaht(parseAmount(amount)); // display only: amounts come from the server

const _bookingStatusTh = {
  'PAID': 'ชำระแล้ว', 'PENDING_SUPPLIER_CONFIRMATION': 'รอร้านยืนยัน', 'CONFIRMED': 'ยืนยันแล้ว', 'REJECTED': 'ร้านปฏิเสธ',
  'IN_PROGRESS': 'กำลังให้บริการ', 'COMPLETED': 'เสร็จสิ้น', 'CANCELLATION_REQUESTED': 'ขอยกเลิก', 'CANCELLED': 'ยกเลิกแล้ว',
};
const _settlementStatusTh = {
  'PENDING': 'รอคำนวณ', 'CALCULATED': 'คำนวณแล้ว', 'UNDER_REVIEW': 'กำลังตรวจสอบ', 'APPROVED': 'อนุมัติแล้ว รอโอน', 'ON_HOLD': 'พักไว้',
  'PAYOUT_PROCESSING': 'กำลังโอน', 'PAID': 'โอนแล้ว', 'FAILED': 'โอนไม่สำเร็จ (ทีมงานกำลังดำเนินการ)',
};

class _ProductsTab extends StatefulWidget {
  const _ProductsTab({super.key});

  @override
  State<_ProductsTab> createState() => _ProductsTabState();
}

class _ProductsTabState extends State<_ProductsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<PartnerController>().loadProducts();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PartnerController>();
    return WorkQueueView<PartnerProduct>(
      name: 'pproducts',
      state: c.products,
      filters: const [],
      onFilter: (_) {},
      onRefresh: () => c.loadProducts(),
      onMore: () => c.loadProducts(more: true),
      itemBuilder: (context, p) => Card(
        key: Key('pproduct-${p.id}'),
        child: ListTile(
          title: Text(p.title),
          subtitle: Text('${p.category} · ${p.confirmationMode == 'INSTANT' ? 'ยืนยันทันที' : 'ร้านยืนยันเอง'}\n'
              '30 วันข้างหน้า: ขายแล้ว ${p.next30Sold} · เหลือ ${p.next30Remaining}'),
          isThreeLine: true,
          trailing: Text(p.priceFrom == null ? 'ยังไม่เปิดขาย' : 'เริ่ม ${_baht(p.priceFrom!)}'),
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ChangeNotifierProvider.value(value: c, child: PartnerAvailabilityScreen(product: p)),
            ));
            if (mounted) await c.loadProducts(); // capacity or price may have changed
          },
        ),
      ),
    );
  }
}

class _BookingsTab extends StatefulWidget {
  const _BookingsTab({super.key});

  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<PartnerController>().loadBookings(status: '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PartnerController>();
    return WorkQueueView<PartnerBooking>(
      name: 'pbookings',
      state: c.bookings,
      filters: const [('', 'ทั้งหมด'), ('PAID', 'ชำระแล้ว'), ('CONFIRMED', 'ยืนยันแล้ว'), ('COMPLETED', 'เสร็จสิ้น'), ('CANCELLED', 'ยกเลิก')],
      onFilter: (s) => c.loadBookings(status: s),
      onRefresh: () => c.loadBookings(),
      onMore: () => c.loadBookings(more: true),
      itemBuilder: (context, b) => Card(
        key: Key('pbooking-${b.id}'),
        child: ListTile(
          title: Text('${b.code} · ${b.title}'),
          subtitle: Text('วันใช้บริการ ${b.serviceDate == null ? '-' : formatDate(b.serviceDate!)} · ${b.quantity} ที่ · ลูกค้า ${b.customerFirstName.isEmpty ? '-' : b.customerFirstName}'),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_baht(b.totalAmount)),
            Text(_bookingStatusTh[b.status] ?? b.status, key: Key('pbooking-${b.id}-status'), style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      ),
    );
  }
}

class _SettlementsTab extends StatefulWidget {
  const _SettlementsTab({super.key});

  @override
  State<_SettlementsTab> createState() => _SettlementsTabState();
}

class _SettlementsTabState extends State<_SettlementsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<PartnerController>().loadSettlements();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PartnerController>();
    final small = Theme.of(context).textTheme.bodySmall;
    return WorkQueueView<PartnerSettlement>(
      name: 'psettlements',
      state: c.settlements,
      filters: const [],
      onFilter: (_) {},
      onRefresh: () => c.loadSettlements(),
      onMore: () => c.loadSettlements(more: true),
      itemBuilder: (context, s) => Card(
        key: Key('psettlement-${s.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('รอบ ${s.periodFrom} – ${s.periodTo}', style: Theme.of(context).textTheme.titleMedium)),
              Chip(label: Text(_settlementStatusTh[s.status] ?? s.status, key: Key('psettlement-${s.id}-status'))),
            ]),
            Text('ยอดขาย ${_baht(s.grossSales)} − ค่าคอมมิชชัน ${_baht(s.commissionTotal)} − ค่าธรรมเนียม ${_baht(s.feesTotal)} − คืนเงิน ${_baht(s.refundsTotal)}', style: small),
            Text('ยอดที่ร้านได้รับ ${_baht(s.netAmount)}', key: Key('psettlement-${s.id}-net'), style: Theme.of(context).textTheme.titleSmall),
            if (s.paidAt != null) Text('โอนเมื่อ ${formatDate(s.paidAt!)}', style: small),
            if (s.onHoldReason != null) Text('พักไว้: ${s.onHoldReason}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
      ),
    );
  }
}

/// Capacity and price per day of one product. Past days are shown but cannot be changed; capacity cannot go below
/// what is already sold (the server enforces both and audits every change).
class PartnerAvailabilityScreen extends StatefulWidget {
  const PartnerAvailabilityScreen({super.key, required this.product});

  final PartnerProduct product;

  @override
  State<PartnerAvailabilityScreen> createState() => _PartnerAvailabilityScreenState();
}

class _PartnerAvailabilityScreenState extends State<PartnerAvailabilityScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<PartnerController>().loadAvailability(widget.product.id);
    });
  }

  Future<void> _edit(PartnerAvailabilityDay day) async {
    final c = context.read<PartnerController>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _AvailabilityDialog(day: day, save: (qty, price) => c.updateAvailability(day, quantityTotal: qty, basePrice: price)),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('บันทึกแล้ว', key: Key('availabilitySaved'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PartnerController>();
    final mine = c.availabilityProductId == widget.product.id;
    Widget body;
    if (!mine || (c.availabilityLoading && c.availability.isEmpty)) {
      body = const Center(child: CircularProgressIndicator());
    } else if (c.availabilityError != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(c.availabilityError!, key: const Key('availabilityError')),
          TextButton(onPressed: () => c.loadAvailability(widget.product.id), child: const Text('ลองใหม่')),
        ]),
      );
    } else if (c.availability.isEmpty) {
      body = const Center(child: Text('ยังไม่มีวันเปิดขายในช่วงนี้', key: Key('availabilityEmpty')));
    } else {
      body = RefreshIndicator(
        onRefresh: () => c.loadAvailability(widget.product.id),
        child: ListView(children: [
          for (final a in c.availability)
            ListTile(
              key: Key('avail-${a.id}'),
              title: Text('${formatDate(a.serviceDate)} · ${a.sku}'),
              subtitle: Text('เปิดขาย ${a.quantityTotal} · ขายแล้ว ${a.quantitySold} · เหลือ ${a.remaining}', key: Key('avail-${a.id}-qty')),
              trailing: Text(_baht(a.basePrice), key: Key('avail-${a.id}-price')),
              enabled: a.editable,
              onTap: a.editable ? () => _edit(a) : null,
            ),
        ]),
      );
    }
    return Scaffold(appBar: AppBar(title: Text(widget.product.title, overflow: TextOverflow.ellipsis)), body: body);
  }
}

class _AvailabilityDialog extends StatefulWidget {
  const _AvailabilityDialog({required this.day, required this.save});

  final PartnerAvailabilityDay day;
  final Future<String?> Function(int? quantityTotal, String? basePrice) save;

  @override
  State<_AvailabilityDialog> createState() => _AvailabilityDialogState();
}

class _AvailabilityDialogState extends State<_AvailabilityDialog> {
  late final _qty = TextEditingController(text: '${widget.day.quantityTotal}');
  late final _price = TextEditingController(text: widget.day.basePrice);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final d = widget.day;
    final qty = int.tryParse(_qty.text.trim());
    final price = _price.text.trim();
    final problem = qty == null || qty < 0 || qty > 100000
        ? 'จำนวนที่เปิดขายต้องเป็นตัวเลข 0-100000'
        : qty < d.quantitySold
            ? 'จำนวนที่เปิดขายต้องไม่น้อยกว่าที่ขายไปแล้ว (${d.quantitySold})'
            : !partnerPriceRe.hasMatch(price)
                ? 'ราคาต้องเป็นตัวเลข ทศนิยมไม่เกิน 2 ตำแหน่ง เช่น 1450.00'
                : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final changedQty = qty! != d.quantityTotal ? qty : null;
    final changedPrice = parseAmount(price) != parseAmount(d.basePrice) ? price : null;
    if (changedQty == null && changedPrice == null) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await widget.save(changedQty, changedPrice);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.day;
    return AlertDialog(
      title: Text('แก้ไขวันที่ ${formatDate(d.serviceDate)}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(key: const Key('availQtyField'), controller: _qty, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'จำนวนที่เปิดขาย (ขายแล้ว ${d.quantitySold})')),
        TextField(key: const Key('availPriceField'), controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'ราคาต่อหน่วย (บาท)')),
        const SizedBox(height: 8),
        Text('ราคาใหม่มีผลกับการจองใหม่เท่านั้น การจองที่ชำระแล้วไม่เปลี่ยน', style: Theme.of(context).textTheme.bodySmall),
        if (_error != null) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_error!, key: const Key('availError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      ]),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(false), child: const Text('ยกเลิก')),
        FilledButton(key: const Key('availSave'), onPressed: _saving ? null : _submit, child: const Text('บันทึก')),
      ],
    );
  }
}
