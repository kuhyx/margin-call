import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('money picks B/M/K/plain and keeps the sign', () {
    expect(money(2.5e9), r'$2.50B');
    expect(money(-1234567), r'-$1.23M');
    expect(money(45000), r'$45.0K');
    expect(money(12), r'$12.00');
    expect(money(-0.5), r'-$0.50');
  });

  test('px has more decimals for smaller prices', () {
    expect(px(123.456), '123.46');
    expect(px(-5.12345), '-5.123');
    expect(px(0.123456), '0.1235');
  });

  test('pct', () {
    expect(pct(0.0123), '1.23%');
    expect(pct(0.5, 0), '50%');
  });

  test('qty groups thousands and trims trailing zeros', () {
    expect(qty(1234567), '1,234,567');
    expect(qty(-1234.5), '-1,234.5');
    expect(qty(12.25), '12.25');
    expect(qty(100), '100');
    expect(qty(-0.001), '0');
    expect(qty(0), '0');
  });

  test('sign', () {
    expect(sign(3), 1);
    expect(sign(-3), -1);
    expect(sign(0), 0);
  });

  test('parseNum', () {
    expect(parseNum(' 12.5 '), 12.5);
    expect(parseNum(''), isNull);
    expect(parseNum('abc'), isNull);
  });

  testWidgets('signColor: success, error, none', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(signColor(ctx, 1), AppStatusColors.light.success);
    expect(signColor(ctx, -1), Theme.of(ctx).colorScheme.error);
    expect(signColor(ctx, 0), isNull);
  });

  test('theme: dark scheme and status colour extension', () {
    final dark = buildDarkTheme();
    expect(dark.colorScheme.brightness, Brightness.dark);
    expect(dark.extension<AppStatusColors>(), AppStatusColors.dark);
    const a = AppStatusColors(success: Color(0xFF000000));
    const b = AppStatusColors(success: Color(0xFFFFFFFF));
    expect(a.copyWith().success, a.success);
    expect(a.copyWith(success: b.success).success, b.success);
    expect(a.lerp(b, 1).success, b.success);
    expect(a.lerp(null, 0.5), same(a));
  });
}
