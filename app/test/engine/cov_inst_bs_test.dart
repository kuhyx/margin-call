import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';

BsInput inp(
  String type, {
  double s = 100,
  double k = 100,
  double t = 1,
  double r = 0.05,
  double sigma = 0.2,
}) => BsInput(type: type, S: s, K: k, T: t, r: r, sigma: sigma);

void main() {
  group('blackScholes known values (S=K=100, T=1, r=5%, sigma=20%)', () {
    test('call', () {
      final g = blackScholes(inp('CALL'));
      expect(g.price, closeTo(10.4506, 1e-4));
      expect(g.delta, closeTo(0.6368, 1e-4));
      expect(g.gamma, closeTo(0.018762, 1e-6));
      expect(g.vega, closeTo(37.5240, 1e-3));
      expect(g.theta, closeTo(-6.4140, 1e-3));
      expect(g.rho, closeTo(53.2325, 1e-3));
    });
    test('put satisfies the known values and put-call parity', () {
      final g = blackScholes(inp('PUT'));
      final c = blackScholes(inp('CALL'));
      expect(g.price, closeTo(5.5735, 1e-4));
      expect(g.delta, closeTo(-0.3632, 1e-4));
      expect(g.gamma, closeTo(c.gamma, 1e-15));
      expect(g.vega, closeTo(c.vega, 1e-12));
      expect(g.theta, closeTo(-1.6579, 1e-3));
      expect(g.rho, closeTo(-41.8905, 1e-3));
      // C - P = S - K e^{-rT}
      expect(c.price - g.price, closeTo(100 - 100 * 0.951229424500714, 1e-9));
    });
  });

  group('degenerate inputs', () {
    test('intrinsic value', () {
      expect(intrinsic('CALL', 110, 100), 10);
      expect(intrinsic('CALL', 90, 100), 0);
      expect(intrinsic('PUT', 90, 100), 10);
      expect(intrinsic('PUT', 110, 100), 0);
    });
    test('at expiry price is intrinsic with delta +-1 or 0', () {
      final c = blackScholes(inp('CALL', s: 110, t: 0));
      expect(
        (c.price, c.delta, c.gamma, c.theta, c.vega, c.rho),
        (10.0, 1.0, 0.0, 0.0, 0.0, 0.0),
      );
      expect(blackScholes(inp('CALL', s: 90, t: -1)).delta, 0);
      final p = blackScholes(inp('PUT', s: 90, t: 1e-7));
      expect(p.price, 10);
      expect(p.delta, -1);
      expect(blackScholes(inp('PUT', s: 110, t: 0)).delta, 0);
    });
    test('zero spot and sigma are floored, not NaN', () {
      final g = blackScholes(inp('CALL', s: 0, sigma: 0));
      expect(g.price.isFinite && g.delta.isFinite, isTrue);
      expect(g.price, closeTo(0, 1e-9));
    });
  });

  group('impliedVol', () {
    test('recovers the volatility used to price (call and put)', () {
      for (final type in ['CALL', 'PUT']) {
        final px = blackScholes(inp(type, sigma: 0.35, k: 105)).price;
        final iv = impliedVol(type, px, 100, 105, 1, 0.05);
        expect(iv, closeTo(0.35, 1e-9));
      }
    });
    test('null when the price is outside the attainable range', () {
      expect(impliedVol('CALL', 1000, 100, 100, 1, 0.05), isNull);
      expect(impliedVol('CALL', 0, 100, 100, 1, 0.05), isNull);
    });
  });
}
