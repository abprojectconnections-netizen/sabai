import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabai_app/src/app.dart';
import 'package:sabai_app/src/core/config/app_config.dart';
import 'package:sabai_app/src/data/repositories/mock_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tabs = ['ค้นหา', 'ทริป', 'ชุมชน', 'การจอง', 'โปรไฟล์'];

Future<void> _start(WidgetTester tester, Size size, {String theme = 'light', String? email}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'settings.theme': theme});
  final repo = MockRepository();
  await tester.pumpWidget(SabaiApp(config: AppConfig.parse(const {}), repository: repo, prefs: await SharedPreferences.getInstance()));
  await tester.pumpAndSettle();
  await tester.tap(find.text('โปรไฟล์'));
  await tester.pumpAndSettle();
  if (email == null) return;
  await tester.tap(find.text('เข้าสู่ระบบ / สมัครสมาชิก'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('emailField')), email);
  await tester.enterText(find.byKey(const Key('passwordField')), 'password123');
  await tester.tap(find.byKey(const Key('submitButton')));
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, String key) async {
  final tile = find.byKey(Key(key));
  await tester.scrollUntilVisible(tile, 120, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

/// The modules each role sees, and the tabs or tools inside them.
const _roles = <String, Map<String, List<String>>>{
  'user@example.com': {'couponsTile': [], 'myReviewsTile': [], 'helpTile': ['myTicketsTile'], 'settingsTile': []},
  'staff@example.com': {'staffQueuesTile': ['tab-disputes', 'tab-tickets', 'tab-partners'], 'moderationTile': []},
  'partner@example.com': {'partnerTile': ['ptab-bookings', 'ptab-settlements']},
  'finance@example.com': {'financeTile': ['ftab-settlements', 'ftab-entity']},
  'admin@example.com': {'adminConsoleTile': ['usersTile', 'flagsTile']},
  'auditor@example.com': {'adminConsoleTile': ['opsAlertsTile', 'auditTile']},
};

void main() {
  testWidgets('phones have the menu at the bottom, wide windows at the side, with the same entries', (tester) async {
    await _start(tester, const Size(400, 800));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    for (final t in _tabs) {
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text(t)), findsOneWidget);
    }

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    for (final t in _tabs) {
      expect(find.descendant(of: find.byType(NavigationRail), matching: find.text(t)), findsOneWidget);
    }
    expect(find.byKey(const Key('helpTile')), findsOneWidget, reason: 'resizing keeps the selected tab');
    await tester.tap(find.text('ค้นหา'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('flightsDemoTile')), findsOneWidget);
  });

  testWidgets('a customer and a guest see no staff section', (tester) async {
    await _start(tester, const Size(400, 1400));
    expect(find.text('ทั่วไป'), findsOneWidget);
    expect(find.text('บัญชีของฉัน'), findsNothing);
    await _start(tester, const Size(400, 1400), email: 'user@example.com');
    expect(find.text('บัญชีของฉัน'), findsOneWidget);
    expect(find.text('ร้านและงานเจ้าหน้าที่'), findsNothing);
  });

  // An overflowing row or a failed layout throws, so walking every module on the smallest phone checks them all.
  for (final theme in ['light', 'dark']) {
    for (final MapEntry(key: email, value: modules) in _roles.entries) {
      testWidgets('320 px, $theme: every module of $email opens without layout errors', (tester) async {
        await _start(tester, const Size(320, 640), theme: theme, email: email);
        expect(Theme.of(tester.element(find.byType(Scaffold).first)).brightness.name, theme);
        for (final MapEntry(key: module, value: inner) in modules.entries) {
          await _open(tester, module);
          for (final i in inner) {
            if (i.contains('tab-')) {
              await tester.ensureVisible(find.byKey(Key(i)));
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(Key(i)));
              await tester.pumpAndSettle();
            } else {
              await _open(tester, i);
              await _back(tester);
            }
          }
          await _back(tester);
        }
      });
    }
  }
}
