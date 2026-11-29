import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/repositories/mock_repository.dart';
import 'package:sabai_app/src/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

ChoiceChip _chip(WidgetTester tester, String date) => tester.widget<ChoiceChip>(find.byKey(Key('day-$date')));

void main() {
  testWidgets('pick a date and quantity, book them, and the calendar shows the day sold out afterwards', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(SabaiApp(
      config: AppConfig.parse(const {}),
      repository: MockRepository(),
      prefs: await SharedPreferences.getInstance(),
    ));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('โปรไฟล์'));
    await _tap(tester, find.text('เข้าสู่ระบบ / สมัครสมาชิก'));
    await tester.enterText(find.byKey(const Key('emailField')), 'demo@example.com');
    await tester.enterText(find.byKey(const Key('passwordField')), 'password123');
    await _tap(tester, find.byKey(const Key('submitButton')));
    await _tap(tester, find.text('ค้นหา'));
    await _tap(tester, find.text('ล้านนา วิว รีสอร์ท'));

    // 7 days from the next available date; the first day with stock is preselected, the third is full
    expect(_chip(tester, '2030-01-10').selected, isTrue);
    expect(_chip(tester, '2030-01-12').onSelected, isNull);
    expect(find.byKey(const Key('day-2030-01-16')), findsOneWidget);
    expect(find.textContaining('เหลือ 5'), findsWidgets);

    // quantity: 1 to 5, capped at what is left
    expect(tester.widget<IconButton>(find.byKey(const Key('qtyMinus'))).onPressed, isNull);
    for (var i = 0; i < 4; i++) {
      await _tap(tester, find.byKey(const Key('qtyPlus')));
    }
    expect(tester.widget<Text>(find.byKey(const Key('qtyValue'))).data, '5');
    expect(tester.widget<IconButton>(find.byKey(const Key('qtyPlus'))).onPressed, isNull);

    await _tap(tester, find.byKey(const Key('bookButton')));
    expect(tester.widget<Text>(find.byKey(const Key('checkoutSummary'))).data, 'วันที่ใช้บริการ 10 ม.ค. 2030 · 5 หน่วย');
    await _tap(tester, find.byKey(const Key('payButton')));
    expect(find.text('จองสำเร็จ'), findsOneWidget);
    expect(find.text('ยอดชำระ ฿7,450'), findsOneWidget); // total from the (simulated) server: 5 × 1,490
    await _tap(tester, find.text('กลับหน้าหลัก'));

    // the five units are gone: 10 Jan is full now and the next day with stock is preselected
    await _tap(tester, find.text('ล้านนา วิว รีสอร์ท'));
    expect(_chip(tester, '2030-01-10').onSelected, isNull);
    expect(_chip(tester, '2030-01-11').selected, isTrue);
    expect(tester.widget<Text>(find.byKey(const Key('qtyValue'))).data, '1');
  });

  testWidgets('a sold-out item shows no calendar and cannot be booked', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(SabaiApp(
      config: AppConfig.parse(const {}),
      repository: MockRepository(),
      prefs: await SharedPreferences.getInstance(),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('อันดามัน บีช วิลลา'), 200, scrollable: find.byType(Scrollable).first);
    await _tap(tester, find.text('อันดามัน บีช วิลลา'));
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('bookButton'))).onPressed, isNull);
  });

  test('the (simulated) server never sells more than is left, and a 409 is reported as SOLD_OUT', () async {
    final repo = MockRepository();
    await repo.login(email: 'demo@example.com', password: 'password123');
    await expectLater(repo.pay(inventoryItemId: 'mock-hotel-1', serviceDate: '2030-01-12'),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'CONFLICT'))); // the full day
    await expectLater(repo.pay(inventoryItemId: 'mock-hotel-1', serviceDate: '2030-01-10', quantity: 21),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'VALIDATION_ERROR')));
    await expectLater(repo.pay(inventoryItemId: 'mock-hotel-1', serviceDate: '2031-01-01'),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'CONFLICT'))); // not on sale that day

    final state = AppState(repo);
    final listing = (await repo.listings()).firstWhere((l) => l.id == 'mock-hotel-1');
    expect(await state.pay(listing, serviceDate: '2030-01-11', quantity: 5), isNotNull);
    expect(await state.pay(listing, serviceDate: '2030-01-11', quantity: 1), isNull);
    expect(state.error, 'ที่ว่างของวันที่เลือกไม่พอแล้ว กลับไปเลือกวันหรือจำนวนใหม่');
    final days = await repo.availability('mock-hotel-1', from: '2030-01-11', to: '2030-01-11');
    expect(days.single.remaining, 0);
  });
}
