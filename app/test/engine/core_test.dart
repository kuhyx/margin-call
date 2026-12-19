import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';

// Reference values printed by the TypeScript engine (core/clock.ts, core/math.ts).
void main() {
  test('clock', () {
    expect(formatDate(1234, 1929), '1934 Q1 D05 11:00');
    expect(tickToDate(487, 2020), (year: 2022, quarter: 1, day: 1, hour: 7));
    expect([isDayStart(16), isDayStart(17)], [true, false]);
    expect(
      [isQuarterEnd(0), isQuarterEnd(60), isQuarterEnd(61)],
      [false, true, false],
    );
    expect(
      [isYearEnd(0), isYearEnd(240), isYearEnd(241)],
      [false, true, false],
    );
    expect(yearFractionPerTick * ticksPerYear, 1);
    expect(borrowFeeDivisor, 1920);
  });

  test('rounding follows JavaScript Math.round', () {
    expect(
      [round(2.5, 0), round(-2.5, 0), round(1.23456789), round(-0.0000005)],
      [3, -2, 1.234568, 0],
    );
    expect(
      [quantize(101.237, 0.05), quantize(-37.63, 0.01), quantize(0.125, 0.25)],
      [101.25, -37.63, 0.25],
    );
  });

  test('normal distribution, clamp, sum', () {
    expect(normCdf(0.3), 0.6179113539151762);
    expect(normCdf(-1.7), 0.04456543333277574);
    expect(normCdf(0), 0.5000000005);
    expect(normPdf(0.7), 0.3122539333667613);
    expect([clamp(5, 0, 1), clamp(-1, 0, 1), clamp(0.5, 0, 1)], [1, 0, 0.5]);
    expect(sum([0.1, 0.2, 0.3]), 0.6000000000000001);
  });

  test('fnv1a hashes UTF-16 code units like JavaScript', () {
    expect(
      [fnv1a(''), fnv1a('margin-call'), fnv1a('żółw€')],
      ['811c9dc5', '450acb26', '1e1e65d5'],
    );
  });
}
