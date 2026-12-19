/// Black-Scholes-Merton pricing and Greeks.
///
///   C = S·N(d1) − K·e^(−rT)·N(d2)
///   P = K·e^(−rT)·N(−d2) − S·N(−d1)
///   d1 = (ln(S/K) + (r + σ²/2)·T) / (σ·√T),  d2 = d1 − σ·√T
///
/// Theta is reported per year (divide by 240 for per-trading-day decay); vega
/// and rho per 1.00 change in σ / r.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';

class BsInput {
  BsInput({
    required this.type,
    required this.S,
    required this.K,
    required this.T,
    required this.r,
    required this.sigma,
  });

  String type;
  double S;
  double K;

  /// Years to expiry.
  double T;
  double r;
  double sigma;
}

const double _minT = 1e-6;

double intrinsic(String type, double S, double K) {
  return type == 'CALL' ? math.max(0, S - K) : math.max(0, K - S);
}

Greeks blackScholes(BsInput inp) {
  final type = inp.type;
  final K = inp.K;
  final r = inp.r;
  // Underlying can be quoted at or below zero (e.g. futures). Fall back to
  // intrinsic-like pricing.
  final S = math.max(inp.S, 1e-9);
  final T = math.max(inp.T, 0);
  final sigma = math.max(inp.sigma, 1e-6);
  if (T <= _minT) {
    final itm = type == 'CALL' ? S > K : S < K;
    return Greeks(
      price: intrinsic(type, S, K),
      delta: itm ? (type == 'CALL' ? 1 : -1) : 0,
      gamma: 0,
      theta: 0,
      vega: 0,
      rho: 0,
    );
  }
  final sqrtT = math.sqrt(T);
  final d1 = (fdLog(S / K) + (r + 0.5 * sigma * sigma) * T) / (sigma * sqrtT);
  final d2 = d1 - sigma * sqrtT;
  final disc = fdExp(-r * T);
  final pdf = normPdf(d1);
  final gamma = pdf / (S * sigma * sqrtT);
  final vega = S * pdf * sqrtT;
  if (type == 'CALL') {
    final nd1 = normCdf(d1);
    final nd2 = normCdf(d2);
    return Greeks(
      price: S * nd1 - K * disc * nd2,
      delta: nd1,
      gamma: gamma,
      theta: -(S * pdf * sigma) / (2 * sqrtT) - r * K * disc * nd2,
      vega: vega,
      rho: K * T * disc * nd2,
    );
  }
  final nmd1 = normCdf(-d1);
  final nmd2 = normCdf(-d2);
  return Greeks(
    price: K * disc * nmd2 - S * nmd1,
    delta: -nmd1,
    gamma: gamma,
    theta: -(S * pdf * sigma) / (2 * sqrtT) + r * K * disc * nmd2,
    vega: vega,
    rho: -K * T * disc * nmd2,
  );
}

/// Implied volatility by bisection (returns null if price outside
/// no-arbitrage bounds).
double? impliedVol(
  String type,
  double price,
  double S,
  double K,
  double T,
  double r,
) {
  final lo0 = blackScholes(
    BsInput(type: type, S: S, K: K, T: T, r: r, sigma: 0.0001),
  ).price;
  final hi0 = blackScholes(
    BsInput(type: type, S: S, K: K, T: T, r: r, sigma: 10),
  ).price;
  if (price < lo0 - 1e-9 || price > hi0 + 1e-9) return null;
  var lo = 0.0001;
  var hi = 10.0;
  for (var i = 0; i < 100; i++) {
    final mid = (lo + hi) / 2;
    final p = blackScholes(
      BsInput(type: type, S: S, K: K, T: T, r: r, sigma: mid),
    ).price;
    if (p > price) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return (lo + hi) / 2;
}
