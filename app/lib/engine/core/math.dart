/// Numeric helpers, matching the TypeScript engine's `core/math.ts` exactly.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/rng.dart';

double clamp(double x, double lo, double hi) => x < lo ? lo : (x > hi ? hi : x);

/// JavaScript `Math.round`: halves round toward +infinity
/// (Dart's `round` rounds them away from zero).
double jsRound(double x) {
  final f = x.floorToDouble();
  return x - f >= 0.5 ? f + 1 : f;
}

double round(double x, [int dp = 6]) {
  final f = math.pow(10, dp).toDouble();
  return jsRound(x * f) / f;
}

/// Quantize a price onto the instrument's tick grid. Works for negative prices.
double quantize(double price, double tickSize) =>
    round(jsRound(price / tickSize) * tickSize, 8);

/// Abramowitz-Stegun style erf-based standard normal CDF (max err ~1e-7).
double normCdf(double x) {
  const a1 = 0.254829592;
  const a2 = -0.284496736;
  const a3 = 1.421413741;
  const a4 = -1.453152027;
  const a5 = 1.061405429;
  const p = 0.3275911;
  final sign = x < 0 ? -1 : 1;
  final z = x.abs() / math.sqrt2;
  final t = 1 / (1 + p * z);
  final y =
      1 - ((((a5 * t + a4) * t + a3) * t + a2) * t + a1) * t * fdExp(-z * z);
  return 0.5 * (1 + sign * y);
}

double normPdf(double x) => fdExp(-0.5 * x * x) / math.sqrt(2 * math.pi);

double sum(Iterable<double> xs) => xs.fold(0, (a, b) => a + b);

/// FNV-1a 32-bit hash of a string (save checksums, determinism checks).
/// Hashes UTF-16 code units, like JavaScript `charCodeAt`.
String fnv1a(String str) {
  var h = 0x811c9dc5;
  for (final c in str.codeUnits) {
    h = imul32(h ^ c, 0x01000193);
  }
  return h.toRadixString(16).padLeft(8, '0');
}
