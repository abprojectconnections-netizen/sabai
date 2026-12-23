import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/models/community_models.dart';
import 'package:sabai_app/src/data/models/partner_models.dart';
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
    await tester.ensureVisible(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbooking-mock-pb-1')), findsOneWidget);
    expect(find.textContaining('ลูกค้า สมชาย'), findsOneWidget, reason: 'first name only');
    await tester.ensureVisible(find.byKey(const Key('ptab-settlements')));
    await tester.pumpAndSettle();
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
    expect(tester.widget<Text>(find.byKey(const Key('psettlement-mock-ps-1-invoice'))).data, 'ใบกำกับภาษีค่าคอมมิชชันจาก Sabai: CI2029-000001');
    expect(find.byKey(const Key('psettlement-mock-ps-2-invoice')), findsNothing, reason: 'not paid yet: no invoice');
    await tester.tap(find.byKey(const Key('psettlement-mock-ps-1-print')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('taxDocProblem'))).data, 'โหมดสาธิต: เปิดใบกำกับภาษีได้เมื่อเชื่อมต่อเซิร์ฟเวอร์จริง');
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

  testWidgets('owner changes capacity and price of a day; below sold is refused', (tester) async {
    await _openPartner(tester, 'partner@example.com');
    await tester.tap(find.byKey(const Key('pproduct-mock-sp-1')));
    await tester.pumpAndSettle();
    const day = Key('avail-mock-sp-1-d0');
    expect(find.byKey(day), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('avail-mock-sp-1-d0-qty'))).data, 'เปิดขาย 20 · ขายแล้ว 5 · เหลือ 15');
    await tester.tap(find.byKey(day));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('availQtyField')), '4');
    await tester.tap(find.byKey(const Key('availSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('availError')), findsOneWidget, reason: 'below the 5 already sold');
    await tester.enterText(find.byKey(const Key('availQtyField')), '30');
    await tester.enterText(find.byKey(const Key('availPriceField')), '1390');
    await tester.tap(find.byKey(const Key('availSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('availSave')), findsNothing, reason: 'dialog closed');
    expect(tester.widget<Text>(find.byKey(const Key('avail-mock-sp-1-d0-qty'))).data, 'เปิดขาย 30 · ขายแล้ว 5 · เหลือ 25');
    expect(tester.widget<Text>(find.byKey(const Key('avail-mock-sp-1-d0-price'))).data, '฿1,390');
  });

  test('mock availability follows the server rules', () async {
    final admin = MockRepository();
    await admin.login(email: 'partner-admin@example.com', password: 'password123');
    final days = (await admin.partnerAvailability('mock-partner-1', 'mock-sp-2', days: 3)).days;
    expect(days.length, 3);
    final d0 = days.first;
    expect(() => admin.updatePartnerAvailability('mock-partner-1', d0.id, quantityTotal: d0.quantitySold - 1),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)));
    expect(() => admin.updatePartnerAvailability('mock-partner-1', d0.id, basePrice: '1.234'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 400)));
    expect((await admin.updatePartnerAvailability('mock-partner-1', d0.id, basePrice: '700')).basePrice, '700.00');
    final finance = MockRepository();
    await finance.login(email: 'partner-finance@example.com', password: 'password123');
    expect(() => finance.partnerAvailability('mock-partner-1', 'mock-sp-1'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
  });

  test('HTTP: availability list and update', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path}?${req.url.query} ${req.body}');
        const row = {'id': 'a1', 'inventory_item_id': 'i1', 'sku': 'DAY', 'service_date': '2030-02-01', 'quantity_total': 12, 'quantity_sold': 3,
          'base_price': '1450.00', 'currency': 'THB', 'editable': true};
        return switch ((req.method, req.url.path)) {
          ('GET', _) => _json(200, {'data': {'items': [row], 'inventory_items': [{'id': 'i1', 'sku': 'DAY', 'status': 'ACTIVE'}], 'from': '2030-02-01', 'days': 30}}),
          ('PATCH', '/partner/p1/inventory-items/i1') => _json(200, {'data': {'id': 'i1', 'sku': 'DAY', 'status': 'PAUSED'}}),
          ('PATCH', _) => _json(200, {'data': row}),
          ('POST', _) => _json(201, {'data': {'created': 4, 'skipped': 1}}),
          _ => _json(404, {'error': {'code': 'NOT_FOUND', 'message': 'x'}}),
        };
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    final view = await repo.partnerAvailability('p1', 'sp1');
    final d = view.days.single;
    expect([d.quantityTotal, d.quantitySold, d.remaining, d.basePrice, d.editable], [12, 3, 9, '1450.00', true]);
    expect([view.items.single.id, view.items.single.active], ['i1', true]);
    await repo.updatePartnerAvailability('p1', 'a1', quantityTotal: 12, basePrice: '1450.00');
    expect(await repo.openPartnerDays('p1', 'sp1', inventoryItemId: 'i1', from: '2030-02-01', to: '2030-02-05', quantityTotal: 8, basePrice: '900.00'), (4, 1));
    expect((await repo.setPartnerItemStatus('p1', 'i1', 'PAUSED')).status, 'PAUSED');
    expect(seen, [
      'GET /partner/p1/products/sp1/availability?days=30 ',
      'PATCH /partner/p1/availability/a1? {"quantity_total":12,"base_price":"1450.00"}',
      'POST /partner/p1/products/sp1/availability? {"inventory_item_id":"i1","from":"2030-02-01","to":"2030-02-05","quantity_total":8,"base_price":"900.00"}',
      'PATCH /partner/p1/inventory-items/i1? {"status":"PAUSED"}',
    ]);
  });

  testWidgets('partner admin opens more sale days and pauses the item', (tester) async {
    await _openPartner(tester, 'partner-admin@example.com');
    await tester.tap(find.byKey(const Key('pproduct-mock-sp-2')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('itemStatus-mock-sp-2-item'))).data, 'กำลังขาย');

    await tester.tap(find.byKey(const Key('openDaysButton')));
    await tester.pumpAndSettle();
    // defaults continue after the last listed day (14 mock days), 30 days long
    final from = DateTime.now().toUtc().add(const Duration(days: 14)).toIso8601String().substring(0, 10);
    expect(tester.widget<TextField>(find.byKey(const Key('openDaysFrom'))).controller!.text, from);
    await tester.enterText(find.byKey(const Key('openDaysPrice')), '1.234');
    await tester.tap(find.byKey(const Key('openDaysSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('openDaysError')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('openDaysPrice')), '700');
    await tester.enterText(find.byKey(const Key('openDaysQty')), '8');
    await tester.tap(find.byKey(const Key('openDaysSave')));
    await tester.pumpAndSettle();
    expect(find.text('เปิดขายเพิ่ม 30 วัน'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(Key('avail-mock-sp-2-$from')), 300);
    expect(tester.widget<Text>(find.byKey(Key('avail-mock-sp-2-$from-price'))).data, '฿700');

    await tester.scrollUntilVisible(find.byKey(const Key('itemSwitch-mock-sp-2-item')), -300);
    await tester.tap(find.byKey(const Key('itemSwitch-mock-sp-2-item')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('itemStatus-mock-sp-2-item'))).data, 'พักการขาย ลูกค้าจองใหม่ไม่ได้');
  });

  test('mock opening days and pausing follow the server rules', () async {
    final owner = MockRepository();
    await owner.login(email: 'partner@example.com', password: 'password123');
    final today = DateTime.now().toUtc();
    String d(int n) => today.add(Duration(days: n)).toIso8601String().substring(0, 10);
    expect(await owner.openPartnerDays('mock-partner-1', 'mock-sp-1', inventoryItemId: 'mock-sp-1-item', from: d(12), to: d(15), quantityTotal: 5, basePrice: '100'), (2, 2));
    for (final bad in [(d(-1), d(1)), (d(5), d(4)), (d(1), d(91))]) {
      expect(() => owner.openPartnerDays('mock-partner-1', 'mock-sp-1', inventoryItemId: 'mock-sp-1-item', from: bad.$1, to: bad.$2, quantityTotal: 5, basePrice: '100'),
          throwsA(isA<ApiError>().having((e) => e.status, 'status', 400)), reason: '$bad');
    }
    expect(() => owner.openPartnerDays('mock-partner-1', 'mock-sp-1', inventoryItemId: 'mock-sp-2-item', from: d(1), to: d(2), quantityTotal: 5, basePrice: '100'),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
    expect(() => owner.setPartnerItemStatus('mock-partner-1', 'mock-sp-1-item', 'RETIRED'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 400)));
    expect((await owner.setPartnerItemStatus('mock-partner-1', 'mock-sp-1-item', 'PAUSED')).active, isFalse);
  });

  testWidgets('owner confirms one paid booking and declines another', (tester) async {
    await _openPartner(tester, 'partner@example.com');
    await tester.ensureVisible(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbooking-mock-pb-1-confirm')), findsNothing, reason: 'already confirmed');

    await tester.ensureVisible(find.byKey(const Key('pbooking-mock-pb-2-confirm')));
    await tester.tap(find.byKey(const Key('pbooking-mock-pb-2-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBookingOk')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('pbooking-mock-pb-2-status'))).data, 'ยืนยันแล้ว');
    expect(find.byKey(const Key('pbooking-mock-pb-2-confirm')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('pbooking-mock-pb-4-decline')));
    await tester.tap(find.byKey(const Key('pbooking-mock-pb-4-decline')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('declineReason')), 'no');
    await tester.tap(find.byKey(const Key('declineOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('declineError')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('declineReason')), 'เรือเสีย ออกทริปวันนั้นไม่ได้');
    await tester.tap(find.byKey(const Key('declineOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbooking-mock-pb-4-declined')), findsOneWidget);
    expect(find.byKey(const Key('pbooking-mock-pb-4-confirm')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('pbooking-mock-pb-4-status'))).data, 'ชำระแล้ว', reason: 'declining moves no money and keeps the status');
  });

  test('mock booking actions follow the server rules', () async {
    final admin = MockRepository();
    await admin.login(email: 'partner-admin@example.com', password: 'password123');
    await admin.confirmPartnerBooking('mock-partner-1', 'mock-pb-2');
    expect(() => admin.confirmPartnerBooking('mock-partner-1', 'mock-pb-2'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)));
    expect(() => admin.declinePartnerBooking('mock-partner-1', 'mock-pb-5', 'no'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 400)));
    await admin.declinePartnerBooking('mock-partner-1', 'mock-pb-5', 'ไม่มีรถว่าง');
    expect(() => admin.confirmPartnerBooking('mock-partner-1', 'mock-pb-5'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 409)));
    expect((await admin.partnerBookings('mock-partner-1', status: 'PAID')).items.map((b) => (b.id, b.declined)), [('mock-pb-4', false), ('mock-pb-5', true)]);
    final finance = MockRepository();
    await finance.login(email: 'partner-finance@example.com', password: 'password123');
    expect(() => finance.confirmPartnerBooking('mock-partner-1', 'mock-pb-4'), throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)));
  });

  test('HTTP: confirm and decline', () async {
    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.method} ${req.url.path} ${req.body}');
        return req.url.path.endsWith('/confirm')
            ? _json(200, {'data': {'id': 'b1', 'status': 'CONFIRMED'}})
            : _json(409, {'error': {'code': 'CONFLICT', 'message': 'this booking was already declined'}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    await repo.confirmPartnerBooking('p1', 'b1');
    await expectLater(repo.declinePartnerBooking('p1', 'b1', 'ไม่มีรถว่าง'), throwsA(isA<ApiError>().having((e) => e.code, 'code', 'CONFLICT')));
    expect(seen, ['POST /partner/p1/bookings/b1/confirm ', 'POST /partner/p1/bookings/b1/decline {"reason":"ไม่มีรถว่าง"}']);
    expect(PartnerBooking.fromJson({'id': 'x', 'status': 'PAID', 'declined': true}).actionable, isFalse);
  });

  testWidgets('the bookings tab counts what waits for the partner and filters it', (tester) async {
    await _openPartner(tester, 'partner@example.com');
    expect(find.descendant(of: find.byKey(const Key('ptab-bookings')), matching: find.text('การจอง (3)')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ptab-bookings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('qf-pbookings-TO_CONFIRM')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pbooking-mock-pb-1')), findsNothing, reason: 'already confirmed');
    expect(find.byKey(const Key('pbooking-mock-pb-3')), findsNothing, reason: 'cancelled');
    expect(find.byKey(const Key('pbooking-mock-pb-2')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('pbooking-mock-pb-2-confirm')));
    await tester.tap(find.byKey(const Key('pbooking-mock-pb-2-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBookingOk')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('ptab-bookings')), matching: find.text('การจอง (2)')), findsOneWidget);
  });

  test('mock and HTTP: bookings_to_confirm and ?to_confirm', () async {
    final owner = MockRepository();
    await owner.login(email: 'partner@example.com', password: 'password123');
    expect((await owner.partnerMemberships()).single.bookingsToConfirm, 3);
    expect((await owner.partnerBookings('mock-partner-1', toConfirm: true)).items.map((b) => b.id), ['mock-pb-2', 'mock-pb-4', 'mock-pb-5']);
    await owner.declinePartnerBooking('mock-partner-1', 'mock-pb-5', 'ไม่มีรถว่าง');
    expect((await owner.partnerMemberships()).single.bookingsToConfirm, 2);
    final finance = MockRepository();
    await finance.login(email: 'partner-finance@example.com', password: 'password123');
    expect((await finance.partnerMemberships()).single.bookingsToConfirm, 0);

    final seen = <String>[];
    final repo = HttpRepository(
      baseUrl: 'https://api.example.test',
      mode: ApiMode.beta,
      client: MockClient((req) async {
        if (req.url.path == '/auth/login') {
          return _json(200, {'data': {'access_token': 'tok', 'token_type': 'Bearer', 'user': {'id': 'u', 'email': 'a@b.c', 'display_name': 'A'}}});
        }
        seen.add('${req.url.path}?${req.url.query}');
        return req.url.path == '/partner/me'
            ? _json(200, {'data': {'partners': [{'partner_id': 'p1', 'legal_name': 'ร้าน', 'status': 'APPROVED', 'member_role': 'OWNER', 'can_manage': true, 'can_finance': true, 'bookings_to_confirm': 4}]}})
            : _json(200, {'data': {'items': [], 'total': 0}});
      }),
    );
    await repo.login(email: 'a@b.c', password: 'password1');
    expect((await repo.partnerMemberships()).single.bookingsToConfirm, 4);
    await repo.partnerBookings('p1', toConfirm: true);
    expect(seen.last, '/partner/p1/bookings?limit=20&offset=0&to_confirm=true');
  });
}
