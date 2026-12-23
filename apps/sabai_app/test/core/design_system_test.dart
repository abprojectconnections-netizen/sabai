import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabai_app/src/core/theme/app_theme.dart';
import 'package:sabai_app/src/core/widgets/sabai_ui.dart';

double _contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l.last + 0.05) / (l.first + 0.05);
}

Widget _app(Widget home, [Brightness b = Brightness.light]) => MaterialApp(theme: buildSabaiTheme(b), home: Scaffold(body: home));

Color? _background(WidgetTester tester, Key key) =>
    tester.widget<Material>(find.descendant(of: find.byKey(key), matching: find.byType(Material)).first).color;

void main() {
  for (final b in Brightness.values) {
    test('${b.name}: text colours keep at least 4.5:1 on their backgrounds', () {
      final theme = buildSabaiTheme(b);
      final s = theme.colorScheme;
      final paper = theme.scaffoldBackgroundColor;
      final pairs = <String, (Color, Color)>{
        'primary button': (s.onPrimary, s.primary),
        'primary text on card': (s.primary, s.surface),
        'primary text on page': (s.primary, paper),
        'danger button': (s.onError, s.error),
        'error text on page': (s.error, paper),
        'secondary text on card': (s.onSurfaceVariant, s.surface),
        'secondary text on page': (s.onSurfaceVariant, paper),
        'secondary text on unread row': (s.onSurfaceVariant, s.primaryContainer),
        'menu icon': (s.onPrimaryContainer, s.primaryContainer),
        'notice': (s.onTertiaryContainer, theme.extension<SabaiStatusColors>()!.warning.bg),
      };
      for (final t in StatusTone.values) {
        final c = theme.extension<SabaiStatusColors>()!.tone(t);
        pairs['status ${t.name}'] = (c.fg, c.bg);
      }
      final low = {for (final e in pairs.entries) if (_contrast(e.value.$1, e.value.$2) < 4.5) e.key: _contrast(e.value.$1, e.value.$2)};
      expect(low, isEmpty);
    });
  }

  testWidgets('filled, outlined and text buttons share one height and corner radius', (tester) async {
    await tester.pumpWidget(_app(Column(children: [
      FilledButton(onPressed: () {}, child: const Text('a')),
      OutlinedButton(onPressed: () {}, child: const Text('b')),
      TextButton(onPressed: () {}, child: const Text('c')),
    ])));
    final heights = [FilledButton, OutlinedButton, TextButton].map((t) => tester.getSize(find.byType(t)).height).toSet();
    expect(heights, {48.0});
    final shapes = [
      for (final m in tester.widgetList<Material>(find.descendant(of: find.byType(Column), matching: find.byType(Material))))
        ((m.shape as RoundedRectangleBorder).borderRadius as BorderRadius).topLeft.x,
    ];
    expect(shapes.toSet(), {SabaiRadius.button});
  });

  test('one status code has one tone in every module', () {
    expect(statusTone('PAID'), StatusTone.success);
    expect(statusTone('UNDER_REVIEW'), StatusTone.warning);
    expect(statusTone('PROCESSING'), StatusTone.info);
    expect(statusTone('REJECTED'), StatusTone.danger);
    expect(statusTone('SOMETHING_NEW'), StatusTone.neutral);
  });

  testWidgets('confirmDialog: destructive actions are red, dismissing means no', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    final error = Theme.of(ctx).colorScheme.error;
    final primary = Theme.of(ctx).colorScheme.primary;

    var answer = confirmDialog(ctx, title: 'ลบ?', confirmKey: const Key('ok'), destructive: true);
    await tester.pumpAndSettle();
    expect(_background(tester, const Key('ok')), error);
    await tester.tapAt(const Offset(5, 5)); // outside the dialog
    await tester.pumpAndSettle();
    expect(await answer, isFalse);

    answer = confirmDialog(ctx, title: 'ยืนยัน?', confirmKey: const Key('ok'));
    await tester.pumpAndSettle();
    expect(_background(tester, const Key('ok')), primary);
    await tester.tap(find.byKey(const Key('ok')));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('reasonDialog: a required reason cannot be blank and comes back trimmed; cancel gives null', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    Future<String?> ask() => reasonDialog(ctx,
        title: 'ระงับ?', label: 'เหตุผล', confirmLabel: 'ระงับ', fieldKey: const Key('f'), confirmKey: const Key('ok'), minLength: 3, maxLength: 50, tooShort: 'สั้นเกินไป');

    var answer = ask();
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('f')), '     ');
    await tester.tap(find.byKey(const Key('ok')));
    await tester.pumpAndSettle();
    expect(find.text('สั้นเกินไป'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('f')), '  สแปม  ');
    await tester.tap(find.byKey(const Key('ok')));
    await tester.pumpAndSettle();
    expect(await answer, 'สแปม');

    answer = ask();
    await tester.pumpAndSettle();
    await tester.tap(find.text('ยกเลิก'));
    await tester.pumpAndSettle();
    expect(await answer, isNull);
  });

  testWidgets('ErrorState offers a retry; an empty MenuSection shows no heading', (tester) async {
    var retries = 0;
    await tester.pumpWidget(_app(Column(children: [
      const MenuSection(title: 'หัวข้อว่าง', children: []),
      ErrorState(message: 'โหลดไม่สำเร็จ', onRetry: () => retries++),
    ])));
    expect(find.text('หัวข้อว่าง'), findsNothing);
    await tester.tap(find.text('ลองอีกครั้ง'));
    expect(retries, 1);
  });
}
