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

Future<void> _openPartner(WidgetTester tester, String email) async {
  tester.view.physicalSize = const Size(420, 1600);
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
  final tile = find.byKey(const Key('partnerTile'));
  if (tile.evaluate().isEmpty) return;
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

void main() {
  test('who is a partner user follows the server permissions', () {
    expect(const AccountInfo(permissions: ['partner.manage.own']).isPartnerUser, isTrue);
    expect(const AccountInfo(permissions: ['settlement.read.own']).isPartnerUser, isTrue);
    expect(const AccountInfo(permissions: ['settlement.review', 'portal.read']).isPartnerUser, isFalse, reason: 'platform finance is not a partner');
  });

  for (final email in ['demo@example.com', 'staff@example.com', 'finance@example.com', 'admin@example.com']) {
    testWidgets('$email has no partner entry', (tester) async {
      await _openPartner(tester, email);
      expect(find.text('เข้าสู่ระบบ / สมัครสมาชิก'), findsNothing, reason: 'signed in');
      expect(find.byKey(const Key('partnerTile')), findsNothing);
    });
  }

  testWidgets('the owner sees products, bookings and settlements of their partner', (tester) async {
    await _openPartner(tester, 'partner@example.com');
    expect(tester.widget<Text>(find.byKey(const Key('partnerRole'))).data, 'เจ้าของ');
    for (final t in ['products', 'bookings', 'settlements']) {
      expect(find.byKey(Key('ptab-$t')), findsOneWidget, reason: t);
    }
    expect(find.byKey(const Key('pproduct-mock-sp-1')), findsOneWidget);
    expect(find.text('เริ่ม ฿1,490'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbooking-mock-pb-1')), findsOneWidget);
    expect(find.textContaining('ลูกค้า สมชาย'), findsOneWidget, reason: 'first name only');
    await tester.tap(find.byKey(const Key('ptab-settlements')));
    await tester.pumpAndSettle();
    expect(find.text('ยอดที่ร้านได้รับ ฿27,550'), findsOneWidget);
  });

  testWidgets('a partner admin has no settlements tab; partner finance has only settlements', (tester) async {
    await _openPartner(tester, 'partner-admin@example.com');
    expect(find.byKey(const Key('ptab-products')), findsOneWidget);
    expect(find.byKey(const Key('ptab-settlements')), findsNothing);
  });

  testWidgets('partner finance sees settlements only', (tester) async {
    await _openPartner(tester, 'partner-finance@example.com');
    expect(tester.widget<Text>(find.byKey(const Key('partnerRole'))).data, 'การเงินของร้าน');
    expect(find.byKey(const Key('ptab-settlements')), findsOneWidget);
    expect(find.byKey(const Key('ptab-products')), findsNothing);
    expect(find.byKey(const Key('ptab-bookings')), findsNothing);
    expect(find.byKey(const Key('psettlement-mock-ps-1')), findsOneWidget);
  });

  test('mock scopes like the server: other partners are 404, non-partners 403', () async {
    final admin = MockRepository();
    await admin.login(email: 'partner-admin@example.com', password: 'password123');
    expect(() => admin.partnerSettlements('mock-partner-1'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
    expect(() => admin.partnerProducts('someone-else'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
    expect((await admin.partnerBookings('mock-partner-1', status: 'CANCELLED')).items.single.code, 'SB-23990');
    final customer = MockRepository();
    await customer.login(email: 'demo@example.com', password: 'password123');
    expect(() => customer.partnerMemberships(), throwsA(isA<ApiError>().having((e) => e.status, 'status', 403)));
  });

  test('HTTP: partner endpoints and payloads', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}?${req.url.query}');
        return switch (req.url.path) {
          '/partner/me' => _json(200, {'data': {'partners': [{'partner_id': 'p1', 'legal_name': 'ร้าน', 'status': 'APPROVED', 'member_role': 'PARTNER_ADMIN', 'can_manage': true, 'can_finance': false}]}}),
          '/partner/p1/bookings' => _json(200, {'data': {'items': [{'id': 'b1', 'booking_code': 'SB-1', 'status': 'PAID', 'quantity': 2, 'total_amount': '3000.00', 'customer_first_name': 'สมชาย', 'service_date': '2030-02-01'}], 'total': 1}}),
          _ => _json(404, {'error': {'code': 'NOT_FOUND', 'message': 'partner not found'}}),
        };
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    final m = (await repo.partnerMemberships()).single;
    expect([m.partnerId, m.roleTh, m.canManage, m.canFinance], ['p1', 'ผู้ดูแลร้าน', true, false]);
    final b = (await repo.partnerBookings('p1', status: 'PAID')).items.single;
    expect([b.quantity, b.customerFirstName, b.totalAmount], [2, 'สมชาย', '3000.00']);
    expect(() => repo.partnerSettlements('p1'), throwsA(isA<ApiError>()));
    expect(seen.take(2), ['GET /partner/me?', 'GET /partner/p1/bookings?limit=20&offset=0&status=PAID']);
  });
}
