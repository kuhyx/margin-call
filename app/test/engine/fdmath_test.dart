import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/fdmath.dart';

// Values printed by packages/engine/src/core/fdmath.ts. The two ports agree on
// 100k random inputs; these cases pin every branch.
void main() {
  test('exp', () {
    expect(fdExp(-0.3), 0.7408182206817179);
    expect(fdExp(0.3), 1.3498588075760032);
    expect(fdExp(-0.6), 0.5488116360940265);
    expect(fdExp(0.6), 1.8221188003905089);
    expect(fdExp(1), 2.718281828459045);
    expect(fdExp(-12.5), 0.000003726653172078671);
    expect(fdExp(12.5), 268337.2865208745);
    expect(fdExp(1e-30), 1);
    expect(fdExp(-709), 1.216780750623423e-308);
    expect(fdExp(709.7), 1.6549840276802644e+308);
    expect(fdExp(-745.1), 5e-324);
    expect(fdExp(-800), 0);
    expect(fdExp(800), double.infinity);
    expect(fdExp(double.infinity), double.infinity);
    expect(fdExp(double.nan).isNaN, isTrue);
    expect(fdExp(double.negativeInfinity), 0);
  });
  test('log', () {
    expect(fdLog(0), double.negativeInfinity);
    expect(fdLog(0.0123), -4.398156016603766);
    expect(fdLog(0.5), -0.6931471805599453);
    expect(fdLog(-1).isNaN, isTrue);
    expect(fdLog(1), 0);
    expect(fdLog(1.0000001), 9.999999505838704e-8);
    expect(fdLog(1 + 1e-7 / 16), 6.250000053506858e-9);
    expect(fdLog(1.4), 0.33647223662121284);
    expect(fdLog(1e-310), -713.8013788281542);
    expect(fdLog(2), 0.6931471805599453);
    expect(fdLog(2 + 1e-7 / 16), 0.6931471836849453);
    expect(fdLog(7.3), 1.9878743481543455);
    expect(fdLog(double.infinity), double.infinity);
  });
  test('cos', () {
    expect(fdCos(-0.5), 0.8775825618903728);
    expect(fdCos(0.5), 0.8775825618903728);
    expect(fdCos(100.25), 0.9607883312760612);
    expect(fdCos(1.5707963267948966), 6.123233995736766e-17);
    expect(fdCos(1e6), 0.9367521275331447);
    expect(fdCos(1e-9), 1);
    expect(fdCos(-2), -0.4161468365471424);
    expect(fdCos(2), -0.4161468365471424);
    expect(fdCos(3 * 1.5707963267948966), -1.8369701987210297e-16);
    expect(fdCos(-3.5), -0.9364566872907963);
    expect(fdCos(3.5), -0.9364566872907963);
    expect(fdCos(3e9), -0.16069024262768705);
    expect(fdCos(-5), 0.28366218546322625);
    expect(fdCos(5), 0.28366218546322625);
    expect(fdCos(6.283185307179586), 1);
    expect(fdCos(-6.5), 0.9765876257280235);
    expect(fdCos(6.5), 0.9765876257280235);
    expect(fdCos(-7), 0.7539022543433046);
  });
  test('pow', () {
    expect(fdPow(0.5, 1075), 0);
    expect(fdPow(2, -1075.0000000000002), 0);
    expect(fdPow(0.5, -3e9), double.infinity);
    expect(fdPow(0.5, 5e19), 0);
    expect(fdPow(0.98, 33), 0.5134054775281945);
    expect(fdPow(0.999999999, 3e9), 0.04978707251740688);
    expect(fdPow(0.999999999, -5e19), double.infinity);
    expect(fdPow(1.0000001, -3e9), 5.148276544216481e-131);
    expect(fdPow(1.0000001, 3e9), 1.9423975992963885e+130);
    expect(fdPow(1.0125, 20), 1.2820372317085842);
    expect(fdPow(1.0125, 7), 1.0908504703026292);
    expect(fdPow(1.1, 2), 1.2100000000000002);
    expect(fdPow(1.1, 3), 1.3310000000000004);
    expect(fdPow(1.1, 4), 1.4641000000000004);
    expect(fdPow(1, 1e9), 1);
    expect(fdPow(1.9, 5), 24.760989999999993);
    expect(fdPow(1e300, 1500), double.infinity);
    expect(fdPow(1e-310, 1500), 0);
    expect(fdPow(1e-310, 2.5), 0);
    expect(fdPow(2, 1023.5), 1.2711610061536462e+308);
    expect(fdPow(2, 1024), double.infinity);
    expect(fdPow(2, -1060.25), 6.8067e-320);
    expect(fdPow(2, -1074.5), 0);
    expect(fdPow(2, -1075), 0);
    expect(fdPow(-2, 2.5).isNaN, isTrue);
    expect(fdPow(2.25, 0.5), 1.5);
    expect(fdPow(3, 1), 3);
    expect(fdPow(3.7, 2.5), 26.333240780428074);
    expect(fdPow(3.7, -5e19), 0);
    expect(fdPow(3.7, 5e19), double.infinity);
    expect(fdPow(4, -1), 0.25);
    expect(fdPow(5, 0), 1);
    expect(fdPow(double.infinity, 2), double.infinity);
  });
}
