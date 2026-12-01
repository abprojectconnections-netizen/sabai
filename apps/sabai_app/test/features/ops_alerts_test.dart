import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/models/admin_models.dart';
import 'package:sabai_app/src/data/models/community_models.dart';
import 'package:sabai_app/src/data/repositories/http_repository.dart';
import 'package:sabai_app/src/data/repositories/mock_repository.dart';
import 'package:sabai_app/src/state/admin_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(int status, Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), status,
    headers: {'content-type': 'application/json; charset=utf-8'});

Future<void> _signIn(WidgetTester tester, String email) async {
  tester.view.physicalSize = const Size(400, 1400);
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

void main() {
  test('who sees operations alerts follows the server rule', () {
    expect(const AccountInfo(permissions: ['refund.approve']).canViewOpsAlerts, isTrue);
    expect(const AccountInfo(permissions: ['settlement.review']).canViewOpsAlerts, isTrue);
    expect(const AccountInfo(permissions: ['audit.read']).canViewOpsAlerts, isTrue);
    expect(const AccountInfo(permissions: ['user.manage', 'config.manage']).canViewOpsAlerts, isFalse, reason: 'System Admin');
    expect(const AccountInfo(permissions: ['portal.read', 'booking.manage', 'support.manage']).canViewOpsAlerts, isFalse);
    expect(const AccountInfo(permissions: ['portal.read', 'refund.approve']).hasAdminConsole, isTrue, reason: 'a Refund Officer reaches the alerts');
  });

  test('parses the payload, keeps money as strings and tolerates unknown codes', () {
    final o = OpsAlerts.fromJson({
      'generated_at': '2030-01-10T10:00:00Z',
      'alerts': [
        {'code': 'REFUND_STUCK_AT_PSP', 'severity': 'medium', 'count': 3, 'action': 'x', 'items': [{'refund_id': 'r1', 'amount': '1490.00'}]},
        {'code': 'SOMETHING_NEW', 'severity': 'high', 'count': 0, 'items': []},
        'garbage',
      ],
    });
    expect(o.alerts, hasLength(2));
    expect(o.open, 1);
    expect(o.alerts.first.items.single['amount'], '1490.00');
    expect(o.alerts.first.titleTh, 'คืนเงินค้างที่ผู้ให้บริการชำระเงินเกิน 3 วัน');
    expect(o.alerts.last.titleTh, 'SOMETHING_NEW');
  });

  test('HTTP: GET /admin/ops/alerts with the token; a bad payload is an error', () async {
    final seen = <String, String?>{};
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen[req.url.path] = req.headers['Authorization'];
        return _json(200, {'data': {'open': 0, 'alerts': []}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    expect((await repo.adminOpsAlerts()).alerts, isEmpty);
    expect(seen, {'/admin/ops/alerts': 'Bearer tok'});
    final bad = HttpRepository(
        baseUrl: 'https://api.example.test', mode: ApiMode.beta, client: MockClient((_) async => _json(200, {'data': {'open': 0}})));
    expect(() => bad.adminOpsAlerts(), throwsA(isA<ApiError>().having((e) => e.code, 'code', 'BAD_RESPONSE')));
  });

  testWidgets('an auditor opens the alerts from the console: open ones first, with the instruction and the rows', (tester) async {
    await _signIn(tester, 'auditor@example.com');
    await tester.tap(find.byKey(const Key('adminConsoleTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('opsAlertsTile')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('opsSummary'))).data, 'มี 1 เรื่องที่ต้องดำเนินการ');
    expect(tester.widget<Text>(find.byKey(const Key('ops-REFUND_FAILED_AWAITING_RETRY-count'))).data, '1 รายการ');
    expect(tester.widget<Text>(find.byKey(const Key('ops-HOLDS_NOT_RELEASED-count'))).data, 'ปกติ');
    final open = tester.getTopLeft(find.byKey(const Key('ops-REFUND_FAILED_AWAITING_RETRY')));
    final clear = tester.getTopLeft(find.byKey(const Key('ops-HOLDS_NOT_RELEASED')));
    expect(open.dy, lessThan(clear.dy), reason: 'open alerts come first');
    await tester.tap(find.text('คืนเงินล้มเหลว รอทำรายการใหม่'));
    await tester.pumpAndSettle();
    expect(find.textContaining('refund_id: mock-refund-1'), findsOneWidget);
    expect(find.textContaining('amount: 1490.00'), findsOneWidget);
    expect(find.byKey(const Key('retry-mock-refund-1')), findsNothing, reason: 'auditors are read-only');
  });

  Future<void> openFailedRefunds(WidgetTester tester) async {
    await _signIn(tester, 'finance@example.com');
    await tester.tap(find.byKey(const Key('adminConsoleTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('opsAlertsTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('คืนเงินล้มเหลว รอทำรายการใหม่'));
    await tester.pumpAndSettle();
  }

  testWidgets('a Finance Manager retries a failed refund only after confirming, and the alert clears', (tester) async {
    await openFailedRefunds(tester);
    final retry = find.byKey(const Key('retry-mock-refund-1'));
    expect(retry, findsOneWidget);

    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.textContaining('฿1490.00'), findsOneWidget, reason: 'the dialog names the amount');
    await tester.tap(find.byKey(const Key('retryCancel')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('ops-REFUND_FAILED_AWAITING_RETRY-count'))).data, '1 รายการ',
        reason: 'cancel moves no money');

    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('retryConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('ส่งคำขอคืนเงินแล้ว รอผลจากผู้ให้บริการชำระเงิน'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('ops-REFUND_FAILED_AWAITING_RETRY-count'))).data, 'ปกติ');
  });

  test('retry: refund.approve only, and a second retry is a conflict', () async {
    expect(const AccountInfo(permissions: ['refund.approve']).canApproveRefunds, isTrue);
    expect(const AccountInfo(permissions: ['audit.read', 'refund.review']).canApproveRefunds, isFalse);
    final auditor = MockRepository();
    await auditor.login(email: 'auditor@example.com', password: 'password123');
    expect(() => auditor.retryRefund('mock-refund-1'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
    final finance = MockRepository();
    await finance.login(email: 'finance@example.com', password: 'password123');
    expect(await finance.retryRefund('mock-refund-1'), 'PROCESSING');
    expect(() => finance.retryRefund('mock-refund-1'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)));
  });

  test('HTTP: POST /portal/refunds/{id}/execute with the token and returns the status', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path} ${req.headers['Authorization']}');
        if (req.url.path.endsWith('/r%2F1/execute') || req.url.path.endsWith('/r/1/execute')) {
          return _json(409, {'error': {'code': 'CONFLICT', 'message': 'refund is not APPROVED'}});
        }
        return _json(200, {'data': {'id': 'r1', 'status': 'PROCESSING'}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    expect(await repo.retryRefund('r1'), 'PROCESSING');
    expect(seen.single, 'POST /portal/refunds/r1/execute Bearer tok');
    expect(() => repo.retryRefund('r/1'), throwsA(isA<ApiError>()), reason: 'ids are path-encoded; server errors surface');
  });

  testWidgets('a System Admin does not get the alerts tile', (tester) async {
    await _signIn(tester, 'admin@example.com');
    await tester.tap(find.byKey(const Key('adminConsoleTile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('opsAlertsTile')), findsNothing);
    expect(find.byKey(const Key('usersTile')), findsOneWidget);
  });

  test('sign-out clears the alerts so the next person on the device cannot see them', () async {
    final repo = MockRepository();
    await repo.login(email: 'auditor@example.com', password: 'password123');
    final c = AdminController(repo);
    await c.loadOpsAlerts();
    expect(c.ops, isNotNull);
    c.reset();
    expect(c.ops, isNull);
    expect(c.opsError, isNull);
  });
}
