import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/models/community_models.dart';
import 'package:sabai_app/src/data/models/finance_models.dart';
import 'package:sabai_app/src/data/repositories/http_repository.dart';
import 'package:sabai_app/src/data/repositories/mock_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(int status, Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), status,
    headers: {'content-type': 'application/json; charset=utf-8'});

Future<void> _signIn(WidgetTester tester, String email) async {
  tester.view.physicalSize = const Size(400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(SabaiApp(config: AppConfig.parse(const {}), repository: MockRepository(), prefs: await SharedPreferences.getInstance()));
  await tester.pumpAndSettle();
  await tester.tap(find.text('โปรไฟล์'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('เข้าสู่ระบบ / สมัครสมาชิก'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('emailField')), email);
  await tester.enterText(find.byKey(const Key('passwordField')), 'password123');
  await tester.tap(find.byKey(const Key('submitButton')));
  await tester.pumpAndSettle();
}

Future<void> _openFinance(WidgetTester tester) async {
  final tile = find.byKey(const Key('financeTile'));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

void main() {
  test('who sees the finance screen follows the server permissions', () {
    expect(const AccountInfo(permissions: ['refund.review']).hasFinance, isTrue);
    expect(const AccountInfo(permissions: ['refund.approve']).canViewRefundQueue, isTrue, reason: 'CFO approves without refund.review');
    expect(const AccountInfo(permissions: ['settlement.review']).canViewSettlements, isTrue);
    expect(const AccountInfo(permissions: ['refund.approve']).canViewSettlements, isFalse);
    expect(const AccountInfo(permissions: ['audit.read', 'portal.read']).hasFinance, isFalse, reason: 'auditors are not finance');
    expect(const AccountInfo(permissions: ['user.manage', 'config.manage']).hasFinance, isFalse, reason: 'admins have no money permissions');
  });

  for (final email in ['demo@example.com', 'staff@example.com', 'admin@example.com', 'auditor@example.com']) {
    testWidgets('$email has no finance entry', (tester) async {
      await _signIn(tester, email);
      expect(find.text('เข้าสู่ระบบ / สมัครสมาชิก'), findsNothing, reason: 'signed in');
      expect(find.byKey(const Key('financeTile')), findsNothing);
    });
  }

  testWidgets('a Refund Officer sees their limit and can only reject a refund above it', (tester) async {
    await _signIn(tester, 'refund@example.com');
    await _openFinance(tester);
    expect(find.byKey(const Key('ftab-refunds')), findsOneWidget);
    expect(find.byKey(const Key('ftab-settlements')), findsNothing, reason: 'settlements need settlement.review');
    expect(find.text('วงเงินอนุมัติของคุณ: ไม่เกิน ฿5,000'), findsOneWidget);
    expect(find.byKey(const Key('refund-mock-refund-2-approve')), findsOneWidget, reason: '4,200 is within 5,000');
    expect(find.byKey(const Key('refund-mock-refund-3-approve')), findsNothing, reason: '12,500 is above 5,000');
    expect(find.byKey(const Key('refund-mock-refund-3-reject')), findsOneWidget);
  });

  testWidgets('approving asks first; cancel sends nothing, confirm completes and the row leaves the queue', (tester) async {
    await _signIn(tester, 'finance@example.com');
    await _openFinance(tester);
    expect(find.text('วงเงินอนุมัติของคุณ: ไม่เกิน ฿50,000'), findsOneWidget);
    final approve = find.byKey(const Key('refund-mock-refund-3-approve'));
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(find.textContaining('฿12,500'), findsWidgets, reason: 'the dialog names the amount');
    await tester.tap(find.byKey(const Key('financeCancel')));
    await tester.pumpAndSettle();
    expect(approve, findsOneWidget, reason: 'cancel changes nothing');

    await tester.tap(approve);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('financeReason')), 'ซัพพลายเออร์ยกเลิก');
    await tester.tap(find.byKey(const Key('financeConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('คืนเงินสำเร็จแล้ว'), findsOneWidget);
    expect(find.byKey(const Key('refund-mock-refund-3')), findsNothing, reason: 'the queue shows UNDER_REVIEW only');
  });

  testWidgets('settlements: the reviewer of a batch is never offered approval of it', (tester) async {
    await _signIn(tester, 'finance@example.com');
    await _openFinance(tester);
    await tester.ensureVisible(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settlement-mock-batch-2-approve')), findsOneWidget, reason: 'reviewed by someone else');

    await tester.tap(find.byKey(const Key('settlement-mock-batch-1-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('financeConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('บันทึกการตรวจแล้ว'), findsOneWidget);
    expect(find.byKey(const Key('settlement-mock-batch-1-approve')), findsNothing, reason: 'separation of duties');
    expect(tester.widget<Text>(find.byKey(const Key('settlement-mock-batch-1-status'))).data, 'รออนุมัติ');
  });

  testWidgets('settlements: a paid batch gets one commission tax invoice', (tester) async {
    await _signIn(tester, 'finance@example.com');
    await _openFinance(tester);
    await tester.ensureVisible(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    final issue = find.byKey(const Key('settlement-mock-batch-3-commission_invoice'));
    await tester.ensureVisible(issue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settlement-mock-batch-3-invoice')), findsNothing);
    await tester.tap(issue);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('financeConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('ออกใบกำกับภาษีแล้ว'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('settlement-mock-batch-3-invoice'))).data, 'ใบกำกับภาษีค่าคอมมิชชัน CI2029-000001');
    expect(find.byKey(const Key('settlement-mock-batch-3-commission_invoice')), findsNothing, reason: 'issued once');
    expect(find.byKey(const Key('settlement-mock-batch-3-print')), findsOneWidget);
  });

  test('HTTP: commission_invoice posts to the hyphenated endpoint; unknown actions are refused', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}');
        return _json(201, {'data': {'id': 'd1', 'document_no': 'CI2026-000001'}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    await repo.settlementAction(id: 'b1', action: 'commission_invoice');
    expect(seen, ['POST /portal/settlements/b1/commission-invoice']);
    await expectLater(repo.settlementAction(id: 'b1', action: 'delete'), throwsA(isA<ApiError>()));
    expect(seen, hasLength(1));
  });

  testWidgets('legal entity: recorded by one person, never verified by the same person', (tester) async {
    await _signIn(tester, 'finance@example.com');
    await _openFinance(tester);
    await tester.ensureVisible(find.byKey(const Key('ftab-entity')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ftab-entity')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('leStatus'))).data, 'ยังไม่ได้บันทึก');

    await tester.enterText(find.byKey(const Key('leName')), 'บริษัท สบาย จำกัด');
    await tester.enterText(find.byKey(const Key('leTaxId')), '0105556000001'); // wrong check digit
    await tester.enterText(find.byKey(const Key('leAddress')), '99 ถนนทดสอบ กรุงเทพฯ');
    await tester.ensureVisible(find.byKey(const Key('leSave')));
    await tester.tap(find.byKey(const Key('leSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('leInvalid')), findsOneWidget, reason: 'checked before anything is sent');
    expect(find.byKey(const Key('leConfirm')), findsNothing);

    await tester.enterText(find.byKey(const Key('leTaxId')), '0-1055-56000-00-9');
    await tester.tap(find.byKey(const Key('leSave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('บันทึกแล้ว รอผู้อื่นยืนยัน'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('leStatus'))).data, 'รอยืนยันโดยผู้อื่น');
    expect(find.textContaining('ลงท้าย 0009'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('leTaxId'))).controller!.text, isEmpty, reason: 'the full tax ID is not kept on screen');

    await tester.tap(find.byKey(const Key('leVerify')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('คุณเป็นผู้แก้ไขล่าสุด ต้องให้ผู้จัดการการเงินคนอื่นเป็นผู้ยืนยัน'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('leStatus'))).data, 'รอยืนยันโดยผู้อื่น');
  });

  testWidgets('settlements: a partner\'s legal entity opens from its batch', (tester) async {
    await _signIn(tester, 'finance@example.com');
    await _openFinance(tester);
    await tester.ensureVisible(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ftab-settlements')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settlement-mock-batch-1-entity')));
    await tester.pumpAndSettle();
    expect(find.text('นิติบุคคล: ตัวอย่างทัวร์แอนด์เทรเวล'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('leStatus'))).data, 'ยังไม่ได้บันทึก');
  });

  test('mock legal entities: a second person verifies; a change needs a new verification', () async {
    final repo = MockRepository();
    await repo.login(email: 'finance@example.com', password: 'password123');
    const input = LegalEntityInput(legalName: 'ร้านทดสอบ', taxId: '1101700203450', address: 'เชียงใหม่', vatRegistered: true, vatEffectiveFrom: '2020-01-01');
    final e = await repo.saveLegalEntity(input, partnerId: 'p1');
    expect(e.verificationStatus, 'UNVERIFIED');
    expect(() => repo.verifyLegalEntity(e.id), throwsA(isA<ApiError>().having((x) => x.status, 'status', 403)));
    repo.logout();
    await repo.login(email: 'finance@sabai.test', password: 'password123');
    expect((await repo.verifyLegalEntity(e.id)).verified, isTrue);
    expect((await repo.saveLegalEntity(input, partnerId: 'p1')).verified, isTrue, reason: 'unchanged data keeps the verification');
    const changed = LegalEntityInput(legalName: 'ร้านทดสอบ จำกัด', taxId: '1101700203450', address: 'เชียงใหม่');
    expect((await repo.saveLegalEntity(changed, partnerId: 'p1')).verified, isFalse);
    expect(await repo.legalEntity(), isNull, reason: 'Sabai itself is separate');
    expect(() => repo.saveLegalEntity(const LegalEntityInput(legalName: 'x', taxId: '123', address: 'a')), throwsA(isA<ApiError>()));
    final customer = MockRepository();
    await customer.login(email: 'someone@example.com', password: 'password123');
    expect(() => customer.legalEntity(), throwsA(isA<ApiError>().having((x) => x.status, 'status', 403)));
  });

  test('HTTP: print links come from the staff or partner endpoint and are made absolute', () async {
    final seen = <String>[];
    var payload = <String, dynamic>{'path': '/print/tax-documents/d1?exp=1&sig=ab', 'expires_at': '2030-01-01T00:05:00Z'};
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test/api/v1',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path.endsWith('/auth/login')) {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}');
        return _json(200, {'data': payload});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    expect((await repo.taxDocumentPrintLink('d1')).toString(), 'https://api.example.test/api/v1/print/tax-documents/d1?exp=1&sig=ab');
    await repo.taxDocumentPrintLink('d1', partnerId: 'p1');
    expect(seen, ['POST /api/v1/portal/tax-documents/d1/print-link', 'POST /api/v1/partner/p1/tax-documents/d1/print-link']);
    payload = {'path': 'https://evil.example/x'};
    await expectLater(repo.taxDocumentPrintLink('d1'), throwsA(isA<ApiError>().having((e) => e.code, 'code', 'BAD_RESPONSE')));
  });

  test('HTTP: legal entity paths; none recorded yet (404) is null', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}');
        if (req.url.path == '/portal/legal-entities/platform' && req.method == 'GET') {
          return _json(404, {'error': {'code': 'NOT_FOUND', 'message': 'not found'}});
        }
        return _json(200, {'data': {'id': 'e1', 'entity_type': 'PARTNER', 'legal_name': 'P', 'tax_id_last4': '3450', 'vat_registered': false, 'verification_status': 'UNVERIFIED'}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    expect(await repo.legalEntity(), isNull);
    final e = await repo.saveLegalEntity(const LegalEntityInput(legalName: 'P', taxId: '1101700203450', address: 'a'), partnerId: 'p 1');
    expect(e.taxIdLast4, '3450');
    await repo.verifyLegalEntity('e1');
    expect(seen, ['GET /portal/legal-entities/platform', 'PUT /portal/partners/p%201/legal-entity', 'POST /portal/legal-entities/e1/verify']);
  });

  test('mock enforces the same rules as the server', () async {
    final officer = MockRepository();
    await officer.login(email: 'refund@example.com', password: 'password123');
    expect(() => officer.decideRefund(id: 'mock-refund-3', approve: true), throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
    expect(() => officer.financeSettlements(), throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
    expect(await officer.decideRefund(id: 'mock-refund-2', approve: false), 'REJECTED');
    expect(() => officer.decideRefund(id: 'mock-refund-2', approve: true), throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)));
    final auditor = MockRepository();
    await auditor.login(email: 'auditor@example.com', password: 'password123');
    expect(() => auditor.financeRefunds(), throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
  });

  test('HTTP: lists, decisions and settlement actions hit the documented endpoints', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}${req.url.query.isEmpty ? '' : '?${req.url.query}'} ${req.body}'.trim());
        if (req.url.path == '/portal/refunds') {
          return _json(200, {'data': {'items': [{'id': 'r1', 'booking_code': 'SB-1', 'status': 'UNDER_REVIEW', 'requested_amount': '6000.00', 'calculated_amount': null, 'actions': ['reject']}], 'total': 1, 'approval_limit': '5000.00'}});
        }
        if (req.url.path == '/portal/settlements') {
          return _json(200, {'data': {'items': [{'id': 's1', 'partner_name': 'P', 'net_amount': '9500.00', 'status': 'CALCULATED', 'on_hold_reason': null, 'actions': ['review']}], 'total': 1}});
        }
        if (req.url.path.endsWith('/approve') && req.url.path.startsWith('/portal/refunds')) return _json(200, {'data': {'id': 'r1', 'status': 'COMPLETED'}});
        return _json(200, {'data': {'ok': true}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    final page = await repo.financeRefunds(status: 'UNDER_REVIEW');
    expect(page.approvalLimit, '5000.00');
    expect(page.items.single.actions, ['reject']);
    expect(page.items.single.amount, '6000.00', reason: 'falls back to the requested amount');
    expect(await repo.decideRefund(id: 'r1', approve: true, reason: 'ok'), 'COMPLETED');
    final s = await repo.financeSettlements();
    expect(s.items.single.actions, ['review']);
    await repo.settlementAction(id: 's1', action: 'review');
    expect(() => repo.settlementAction(id: 's1', action: 'delete'), throwsA(isA<ApiError>()));
    expect(seen, [
      'GET /portal/refunds?limit=20&offset=0&status=UNDER_REVIEW',
      'POST /portal/refunds/r1/approve {"reason":"ok"}',
      'GET /portal/settlements?limit=20&offset=0',
      'POST /portal/settlements/s1/review',
    ]);
  });
}
