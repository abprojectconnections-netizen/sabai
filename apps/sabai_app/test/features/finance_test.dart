import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/models/community_models.dart';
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
