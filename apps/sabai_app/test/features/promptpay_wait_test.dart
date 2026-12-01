import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/core/errors/api_error.dart';
import 'package:sabai_app/src/data/models/models.dart';
import 'package:sabai_app/src/data/repositories/mock_repository.dart';
import 'package:sabai_app/src/features/booking/promptpay_wait.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Behaves like the real backend with a QR provider (Stripe sandbox): the booking waits for the customer to pay,
/// and GET /bookings/{id} answers from a scripted list of server statuses.
class QrRepository extends MockRepository {
  QrRepository(this.answers, {this.expiresIn = const Duration(minutes: 15)});

  final List<Object> answers; // BookingStatusSnapshot or an error to throw; the last one repeats
  final Duration expiresIn;
  int checks = 0;
  final paid = <String>[];

  @override
  Future<CheckoutResult> pay({
    required String inventoryItemId,
    required String serviceDate,
    int quantity = 1,
    String method = 'PROMPTPAY_QR',
    bool simulateFailure = false,
  }) async {
    paid.add('$inventoryItemId|$serviceDate|$quantity');
    return CheckoutResult(
      bookingId: 'bk-${paid.length}',
      bookingCode: '',
      status: 'PENDING_PAYMENT',
      payableTotal: 1490 * quantity,
      qrPayload: '00020101021229370016A000000677010111',
      paymentStatus: 'PENDING',
      expiresAt: DateTime.now().toUtc().add(expiresIn).toIso8601String(),
    );
  }

  @override
  Future<BookingStatusSnapshot> bookingStatus(String bookingId) async {
    final a = answers[checks < answers.length ? checks : answers.length - 1];
    checks += 1;
    if (a is! BookingStatusSnapshot) throw a;
    return a;
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _toCheckoutAndPay(WidgetTester tester, QrRepository repo) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(SabaiApp(config: AppConfig.parse(const {}), repository: repo, prefs: await SharedPreferences.getInstance()));
  await tester.pumpAndSettle();
  await _tap(tester, find.text('โปรไฟล์'));
  await _tap(tester, find.text('เข้าสู่ระบบ / สมัครสมาชิก'));
  await tester.enterText(find.byKey(const Key('emailField')), 'demo@example.com');
  await tester.enterText(find.byKey(const Key('passwordField')), 'password123');
  await _tap(tester, find.byKey(const Key('submitButton')));
  await _tap(tester, find.text('ค้นหา'));
  await _tap(tester, find.text('ล้านนา วิว รีสอร์ท'));
  await _tap(tester, find.byKey(const Key('bookButton')));
  // pumpAndSettle would never settle while the QR screen's timers run: pump frames explicitly from here on
  await tester.ensureVisible(find.byKey(const Key('payButton')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('payButton')));
  await tester.pump();
  await tester.pump();
}

const _pending = BookingStatusSnapshot(status: 'PENDING_PAYMENT', paymentStatus: 'PENDING');

void main() {
  testWidgets('the QR waits for the server, and only the server\'s PAID shows the booking as successful', (tester) async {
    final repo = QrRepository([_pending, const BookingStatusSnapshot(status: 'PAID', paymentStatus: 'CAPTURED', bookingCode: 'SB-777', payableTotal: 1490)]);
    await _toCheckoutAndPay(tester, repo);

    expect(find.byKey(const Key('promptpayQr')), findsOneWidget);
    expect(tester.widget<QrImageView>(find.byKey(const Key('promptpayQr'))).semanticsLabel, 'QR พร้อมเพย์ ยอด ฿1,490');
    expect(tester.widget<Text>(find.byKey(const Key('qrAmount'))).data, '฿1,490');
    expect(find.textContaining('ชำระภายใน'), findsOneWidget);
    expect(find.text('จองสำเร็จ'), findsNothing);

    await tester.pump(const Duration(seconds: 4)); // server: still pending
    expect(find.byKey(const Key('promptpayQr')), findsOneWidget);
    expect(repo.checks, 1);

    await tester.pump(const Duration(seconds: 4)); // server: PAID
    await tester.pump();
    expect(find.text('จองสำเร็จ'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookingCode'))).data, 'รหัสการจอง SB-777');
    expect(find.byKey(const Key('promptpayQr')), findsNothing);

    await tester.pump(const Duration(seconds: 20));
    expect(repo.checks, 2, reason: 'polling stops once the server has answered');
  });

  testWidgets('"check now" asks the server; a network error keeps waiting', (tester) async {
    final repo = QrRepository([const ApiError(code: 'NETWORK_ERROR', message: 'offline'), _pending]);
    await _toCheckoutAndPay(tester, repo);
    await tester.ensureVisible(find.byKey(const Key('qrCheckNow')));
    await tester.pump(); // lay out the scrolled position before tapping (pumpAndSettle never settles: the countdown ticks)
    await tester.tap(find.byKey(const Key('qrCheckNow')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('qrCheckError')), findsOneWidget);
    expect(find.byKey(const Key('promptpayQr')), findsOneWidget, reason: 'a network blip is not a failed payment');
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('qrCheckError')), findsNothing);
    expect(repo.checks, 2);
    await tester.pumpWidget(const SizedBox()); // stop the timers
  });

  testWidgets('an expired booking is never shown as successful, and can be booked again', (tester) async {
    final repo = QrRepository([const BookingStatusSnapshot(status: 'CANCELLED')], expiresIn: const Duration(seconds: -5));
    await _toCheckoutAndPay(tester, repo);
    await tester.pump(); // the timer is already over: the server is asked at once
    await tester.pump();
    expect(find.byKey(const Key('paymentExpired')), findsOneWidget);
    expect(find.text('จองสำเร็จ'), findsNothing);
    expect(find.byKey(const Key('payButton')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(repo.checks, 1);
  });

  testWidgets('a failed payment reported while waiting stops the wait', (tester) async {
    final repo = QrRepository([const BookingStatusSnapshot(status: 'PENDING_PAYMENT', paymentStatus: 'FAILED')]);
    await _toCheckoutAndPay(tester, repo);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.byKey(const Key('paymentFailed')), findsOneWidget);
    expect(find.byKey(const Key('promptpayQr')), findsNothing);
  });

  test('countdown format', () {
    expect(formatCountdown(900), '15:00');
    expect(formatCountdown(65), '1:05');
    expect(formatCountdown(-1), '0:00');
  });
}
