import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/errors/api_error.dart';
import '../../data/models/finance_models.dart';
import '../../state/finance_controller.dart';

/// Records and verifies the tax identity of Sabai ([partnerId] null) or of one partner (design 0006).
///
/// Rules shown here are enforced by the server: any change makes the entity UNVERIFIED, and the person who last changed
/// it cannot verify it. The tax ID is stored encrypted and only its last four digits come back, so it must be typed in
/// full whenever the entity is saved.
class LegalEntityForm extends StatefulWidget {
  const LegalEntityForm({super.key, this.partnerId});

  final String? partnerId;

  @override
  State<LegalEntityForm> createState() => _LegalEntityFormState();
}

class _LegalEntityFormState extends State<LegalEntityForm> {
  final _name = TextEditingController();
  final _taxId = TextEditingController();
  final _branch = TextEditingController(text: '00000');
  final _address = TextEditingController();
  final _vatFrom = TextEditingController();
  bool _vat = false;
  bool _loading = true;
  bool _busy = false;
  String? _loadError;
  LegalEntity? _entity;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final c in [_name, _taxId, _branch, _address, _vatFrom]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final e = await context.read<FinanceController>().legalEntity(partnerId: widget.partnerId);
      if (!mounted) return;
      setState(() => _show(e));
    } catch (e) {
      if (mounted) setState(() => _loadError = describeApiErrorTh(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(LegalEntity? e) {
    _entity = e;
    if (e == null) return;
    _name.text = e.legalName;
    _branch.text = e.branchCode ?? '00000';
    _address.text = e.address ?? '';
    _vat = e.vatRegistered;
    _vatFrom.text = e.vatEffectiveFrom ?? '';
    _taxId.clear();
  }

  String? _validate() {
    final tax = _taxId.text.replaceAll(RegExp(r'[\s-]'), '');
    if (_name.text.trim().isEmpty) return 'กรอกชื่อนิติบุคคล';
    if (!isValidThaiTaxId(tax)) return 'เลขประจำตัวผู้เสียภาษีต้องมี 13 หลักและถูกต้องตามหลักตรวจสอบ';
    if (!RegExp(r'^[0-9]{5}$').hasMatch(_branch.text.trim())) return 'รหัสสาขาต้องเป็นตัวเลข 5 หลัก (00000 = สำนักงานใหญ่)';
    if (_address.text.trim().isEmpty) return 'กรอกที่อยู่ตามที่จดทะเบียน';
    if (_vat && DateTime.tryParse(_vatFrom.text.trim()) == null) return 'กรอกวันที่เริ่มจด VAT เป็น ปปปป-ดด-วว';
    return null;
  }

  Future<bool> _confirm(String title, String detail, String label) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
            FilledButton(key: const Key('leConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(label)),
          ],
        ),
      ) ==
      true;

  Future<void> _run(Future<LegalEntity> Function() call, String done, String Function(ApiError) explain) async {
    final messenger = ScaffoldMessenger.of(context)..clearSnackBars(); // show this outcome now, not after an older message
    setState(() => _busy = true);
    try {
      final e = await call();
      if (!mounted) return;
      setState(() => _show(e));
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(explain(e))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiErrorTh(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final problem = _validate();
    if (problem != null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(problem, key: const Key('leInvalid'))));
      return;
    }
    if (!await _confirm('บันทึกข้อมูลนิติบุคคล?', 'หลังบันทึก ข้อมูลจะกลับเป็น "รอยืนยัน" และต้องให้ผู้จัดการการเงินคนอื่นตรวจกับเอกสารจดทะเบียนก่อนใช้ออกใบกำกับภาษี',
        'บันทึก')) {
      return;
    }
    if (!mounted) return;
    final c = context.read<FinanceController>();
    final input = LegalEntityInput(
      legalName: _name.text.trim(),
      taxId: _taxId.text.replaceAll(RegExp(r'[\s-]'), ''),
      branchCode: _branch.text.trim(),
      address: _address.text.trim(),
      vatRegistered: _vat,
      vatEffectiveFrom: _vat ? _vatFrom.text.trim() : null,
    );
    await _run(() => c.saveLegalEntity(input, partnerId: widget.partnerId), 'บันทึกแล้ว รอผู้อื่นยืนยัน',
        (e) => e.code == 'VALIDATION_ERROR' ? 'ข้อมูลไม่ถูกต้อง: ${e.message}' : describeApiErrorTh(e));
  }

  Future<void> _verify(LegalEntity e) async {
    if (!await _confirm('ยืนยันข้อมูลนิติบุคคล?', 'ยืนยันว่าตรวจชื่อ เลขประจำตัวผู้เสียภาษี สาขา ที่อยู่ และการจด VAT กับหนังสือรับรองและ ภ.พ.20 แล้ว ระบบจะบันทึกชื่อคุณ',
        'ยืนยัน')) {
      return;
    }
    if (!mounted) return;
    final c = context.read<FinanceController>();
    await _run(() => c.verifyLegalEntity(e.id), 'ยืนยันแล้ว', (err) {
      if (err.status == 403) return 'คุณเป็นผู้แก้ไขล่าสุด ต้องให้ผู้จัดการการเงินคนอื่นเป็นผู้ยืนยัน';
      if (err.status == 409) return 'ข้อมูลนี้ยืนยันไปแล้ว';
      return describeApiErrorTh(err);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_loadError!, key: const Key('leError')),
          TextButton(onPressed: _load, child: const Text('ลองอีกครั้ง')),
        ]),
      );
    }
    final e = _entity;
    final scheme = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(
        child: ListTile(
          leading: Icon(e == null ? Icons.info_outline : (e.verified ? Icons.verified : Icons.hourglass_top),
              color: e?.verified == true ? scheme.primary : scheme.tertiary),
          title: Text(
            e == null ? 'ยังไม่ได้บันทึก' : (e.verified ? 'ยืนยันแล้ว' : 'รอยืนยันโดยผู้อื่น'),
            key: const Key('leStatus'),
          ),
          subtitle: Text(e == null
              ? 'ต้องบันทึกและให้ผู้อื่นยืนยันก่อนจึงจะออกใบกำกับภาษีค่าคอมมิชชันได้'
              : 'เลขประจำตัวผู้เสียภาษีลงท้าย ${e.taxIdLast4 ?? '-'}'),
          trailing: e != null && !e.verified
              ? FilledButton(key: const Key('leVerify'), onPressed: _busy ? null : () => _verify(e), child: const Text('ยืนยัน'))
              : null,
        ),
      ),
      const SizedBox(height: 12),
      TextField(key: const Key('leName'), controller: _name, decoration: const InputDecoration(labelText: 'ชื่อนิติบุคคล (ตามหนังสือรับรอง)')),
      TextField(
        key: const Key('leTaxId'),
        controller: _taxId,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: 'เลขประจำตัวผู้เสียภาษี 13 หลัก',
          helperText: e == null ? null : 'ระบบเก็บแบบเข้ารหัส กรอกเลขเต็มอีกครั้งทุกครั้งที่บันทึก',
        ),
      ),
      TextField(
        key: const Key('leBranch'),
        controller: _branch,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'รหัสสาขา', helperText: '00000 = สำนักงานใหญ่'),
      ),
      TextField(key: const Key('leAddress'), controller: _address, maxLines: 3, decoration: const InputDecoration(labelText: 'ที่อยู่ตามที่จดทะเบียน')),
      SwitchListTile(
        key: const Key('leVat'),
        contentPadding: EdgeInsets.zero,
        title: const Text('จดทะเบียนภาษีมูลค่าเพิ่ม (VAT)'),
        value: _vat,
        onChanged: (v) => setState(() => _vat = v),
      ),
      if (_vat)
        TextField(
          key: const Key('leVatFrom'),
          controller: _vatFrom,
          decoration: const InputDecoration(labelText: 'วันที่เริ่มจด VAT (ปปปป-ดด-วว ค.ศ.)'),
        ),
      const SizedBox(height: 16),
      FilledButton(key: const Key('leSave'), onPressed: _busy ? null : _save, child: const Text('บันทึก')),
    ]);
  }
}
