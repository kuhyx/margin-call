/// fdlibm `exp`, `log`, `cos` and `pow` in plain Dart, op for op the same as
/// the TypeScript engine's `core/fdmath.ts`. Platform math libraries (glibc,
/// Android's bionic, each browser's JS engine) differ in the last bit, and a
/// chaotic market simulation turns that into a different game within a few
/// hundred ticks. With these, a seed plays out identically everywhere.
library;

import 'dart:math' as math;
import 'dart:typed_data';

final ByteData _w = ByteData(8);

int _hi(double x) {
  _w.setFloat64(0, x);
  return _w.getInt32(0);
}

int _lo(double x) {
  _w.setFloat64(0, x);
  return _w.getUint32(4);
}

double _make(int hi, int lo) {
  _w
    ..setInt32(0, hi)
    ..setUint32(4, lo);
  return _w.getFloat64(0);
}

double _withLo(double x, int lo) => _make(_hi(x), lo);
double _withHi(double x, int hi) => _make(hi, _lo(x));

const double _ln2Hi = 6.93147180369123816490e-01;
const double _ln2Lo = 1.90821492927058770002e-10;
const double _p1 = 1.66666666666666019037e-01;
const double _p2 = -2.77777777770155933842e-03;
const double _p3 = 6.61375632143793436117e-05;
const double _p4 = -1.65339022054652515390e-06;
const double _p5 = 4.13813679705723846039e-08;
const double _twom1000 = 9.33263618503218878990e-302;

/// fdlibm `__ieee754_exp`.
double fdExp(double xIn) {
  var x = xIn;
  var hi = 0.0;
  var lo = 0.0;
  var k = 0;
  var hx = _hi(x);
  final xsb = (hx >> 31) & 1;
  hx &= 0x7fffffff;
  if (hx >= 0x40862E42) {
    if (x.isNaN) return x;
    if (x == double.infinity) return x;
    if (x == double.negativeInfinity) return 0;
    if (x > 7.09782712893383973096e+02) return double.infinity;
    if (x < -7.45133219101941108420e+02) return 0;
  }
  if (x == 1.0) return 2.718281828459045235360;
  if (hx > 0x3fd62e42) {
    if (hx < 0x3FF0A2B2) {
      hi = x - (xsb == 0 ? _ln2Hi : -_ln2Hi);
      lo = xsb == 0 ? _ln2Lo : -_ln2Lo;
      k = 1 - xsb - xsb;
    } else {
      k = (1.44269504088896338700e+00 * x + (xsb == 0 ? 0.5 : -0.5)).toInt();
      final t = k.toDouble();
      hi = x - t * _ln2Hi;
      lo = t * _ln2Lo;
    }
    x = hi - lo;
  } else if (hx < 0x3e300000) {
    return 1 + x;
  }
  final t = x * x;
  final twopk = k >= -1021
      ? _make(0x3ff00000 + (k << 20), 0)
      : _make(0x3ff00000 + ((k + 1000) << 20), 0);
  final c = x - t * (_p1 + t * (_p2 + t * (_p3 + t * (_p4 + t * _p5))));
  if (k == 0) return 1 - ((x * c) / (c - 2.0) - x);
  final y = 1 - ((lo - (x * c) / (2.0 - c)) - hi);
  if (k >= -1021) {
    if (k == 1024) return y * 2.0 * 8.98846567431158e307;
    return y * twopk;
  }
  return y * twopk * _twom1000;
}

/// fdlibm `__ieee754_log`.
double fdLog(double xIn) {
  const lg1 = 6.666666666666735130e-01;
  const lg2 = 3.999999999940941908e-01;
  const lg3 = 2.857142874366239149e-01;
  const lg4 = 2.222219843214978396e-01;
  const lg5 = 1.818357216161805012e-01;
  const lg6 = 1.531383769920937332e-01;
  const lg7 = 1.479819860511658591e-01;
  var x = xIn;
  var hx = _hi(x);
  final lx = _lo(x);
  var k = 0;
  if (hx < 0x00100000) {
    if (((hx & 0x7fffffff) | lx) == 0) return double.negativeInfinity;
    if (hx < 0) return double.nan;
    k -= 54;
    x *= 1.80143985094819840000e+16;
    hx = _hi(x);
  }
  if (hx >= 0x7ff00000) return x + x;
  k += (hx >> 20) - 1023;
  hx &= 0x000fffff;
  var i = (hx + 0x95f64) & 0x100000;
  x = _withHi(x, hx | (i ^ 0x3ff00000));
  k += i >> 20;
  final f = x - 1.0;
  final dk = k.toDouble();
  if ((0x000fffff & (2 + hx)) < 3) {
    if (f == 0) return k == 0 ? 0 : dk * _ln2Hi + dk * _ln2Lo;
    final r = f * f * (0.5 - 0.33333333333333333 * f);
    return k == 0 ? f - r : dk * _ln2Hi - ((r - dk * _ln2Lo) - f);
  }
  final s = f / (2.0 + f);
  final z = s * s;
  i = hx - 0x6147a;
  final w = z * z;
  final j = 0x6b851 - hx;
  final t1 = w * (lg2 + w * (lg4 + w * lg6));
  final t2 = z * (lg1 + w * (lg3 + w * (lg5 + w * lg7)));
  i |= j;
  final r = t2 + t1;
  if (i > 0) {
    final hfsq = 0.5 * f * f;
    return k == 0
        ? f - (hfsq - s * (hfsq + r))
        : dk * _ln2Hi - ((hfsq - (s * (hfsq + r) + dk * _ln2Lo)) - f);
  }
  return k == 0
      ? f - s * (f - r)
      : dk * _ln2Hi - ((s * (f - r) - dk * _ln2Lo) - f);
}

double _kernelCos(double x, double y) {
  const c1 = 4.16666666666666019037e-02;
  const c2 = -1.38888888888741095749e-03;
  const c3 = 2.48015872894767294178e-05;
  const c4 = -2.75573143513906633035e-07;
  const c5 = 2.08757232129817482790e-09;
  const c6 = -1.13596475577881948265e-11;
  final z = x * x;
  var w = z * z;
  final r = z * (c1 + z * (c2 + z * c3)) + w * w * (c4 + z * (c5 + z * c6));
  final hz = 0.5 * z;
  w = 1 - hz;
  return w + (((1 - w) - hz) + (z * r - x * y));
}

double _kernelSin(double x, double y) {
  const s1 = -1.66666666666666324348e-01;
  const s2 = 8.33333333332248946124e-03;
  const s3 = -1.98412698298579493134e-04;
  const s4 = 2.75573137070700676789e-06;
  const s5 = -2.50507602534068634195e-08;
  const s6 = 1.58969099521155010221e-10;
  final z = x * x;
  final w = z * z;
  final r = s2 + z * (s3 + z * s4) + z * w * (s5 + z * s6);
  final v = z * x;
  return x - ((z * (0.5 * y - v * r) - y) - v * s1);
}

/// fdlibm `cos` for |x| < 2^20 * pi/2 (larger arguments fall back to libm;
/// the engine only takes the cosine of angles in [0, 2*pi)).
double fdCos(double x) {
  const invpio2 = 6.36619772367581382433e-01;
  const pio2n1 = 1.57079632673412561417e+00;
  const pio2n1t = 6.07710050650619224932e-11;
  const pio2n2 = 6.07710050630396597660e-11;
  const pio2n2t = 2.02226624879595063154e-21;
  const pio2n3 = 2.02226624871116645580e-21;
  const pio2n3t = 8.47842766036889956997e-32;
  final ix = _hi(x) & 0x7fffffff;
  if (ix <= 0x3fe921fb) {
    if (ix < 0x3e46a09e) return 1;
    return _kernelCos(x, 0);
  }
  if (ix >= 0x413921fb) return math.cos(x);
  final small = _smallReduce(x, ix);
  if (small != null) return _cosQuadrant(small.$1, small.$2, small.$3);
  final fn = (x * invpio2 + 6755399441055744.0) - 6755399441055744.0;
  final n = fn.toInt();
  var r = x - fn * pio2n1;
  var w = fn * pio2n1t;
  final j = ix >> 20;
  var y0 = r - w;
  var i = j - ((_hi(y0) >> 20) & 0x7ff);
  if (i > 16) {
    var t = r;
    w = fn * pio2n2;
    r = t - w;
    w = fn * pio2n2t - ((t - r) - w);
    y0 = r - w;
    i = j - ((_hi(y0) >> 20) & 0x7ff);
    if (i > 49) {
      t = r;
      w = fn * pio2n3;
      r = t - w;
      w = fn * pio2n3t - ((t - r) - w);
      y0 = r - w;
    }
  }
  return _cosQuadrant(n, y0, (r - y0) - w);
}

double _cosQuadrant(int n, double y0, double y1) {
  switch (n & 3) {
    case 0:
      return _kernelCos(y0, y1);
    case 1:
      return -_kernelSin(y0, y1);
    case 2:
      return -_kernelCos(y0, y1);
    default:
      return _kernelSin(y0, y1);
  }
}

/// fdlibm's special-cased reduction for |x| <= 9*pi/4 (null: use the medium path).
(int, double, double)? _smallReduce(double x, int ix) {
  const pio2n1 = 1.57079632673412561417e+00;
  const pio2n1t = 6.07710050650619224932e-11;
  if (ix > 0x401c463b) return null;
  final int k;
  if (ix <= 0x400f6a7a) {
    if ((ix & 0xfffff) == 0x921fb) return null;
    k = ix <= 0x4002d97c ? 1 : 2;
  } else if (ix <= 0x4015fdbc) {
    if (ix == 0x4012d97c) return null;
    k = 3;
  } else {
    if (ix == 0x401921fb) return null;
    k = 4;
  }
  if (x > 0) {
    final z = x - k * pio2n1;
    final y0 = z - k * pio2n1t;
    return (k, y0, (z - y0) - k * pio2n1t);
  }
  final z = x + k * pio2n1;
  final y0 = z + k * pio2n1t;
  return (-k, y0, (z - y0) + k * pio2n1t);
}

/// fdlibm `__ieee754_pow` for a finite positive base:
/// the engine raises discount factors and (1 - utilization) to a power. Other
/// inputs fall back to `dart:math`.
double fdPow(double x, double y) {
  if (y == 0) return 1;
  if (x == 1) return 1;
  if (!(x > 0) || x.isInfinite || y.isNaN || y.isInfinite) {
    return math.pow(x, y).toDouble();
  }
  if (y == 1) return x;
  if (y == -1) return 1 / x;
  if (y == 2) return x * x;
  if (y == 3) return x * x * x;
  if (y == 4) {
    final u = x * x;
    return u * u;
  }
  if (y == 0.5) return math.sqrt(x);
  return _powGeneral(x, y);
}

double _powGeneral(double x, double y) {
  const l1 = 5.99999999999994648725e-01;
  const l2 = 4.28571428578550184252e-01;
  const l3 = 3.33333329818377432918e-01;
  const l4 = 2.72728123808534006489e-01;
  const l5 = 2.30660745775561754067e-01;
  const l6 = 2.06975017800338417784e-01;
  const lg2 = 6.93147180559945286227e-01;
  const lg2H = 6.93147182464599609375e-01;
  const lg2L = -1.90465429995776804525e-09;
  const ovt = 8.0085662595372944372e-17;
  const cp = 9.61796693925975554329e-01;
  const cpH = 9.61796700954437255859e-01;
  const cpL = -7.02846165095275826516e-09;
  const ivln2 = 1.44269504088896338700e+00;
  const ivln2H = 1.44269502162933349609e+00;
  const ivln2L = 1.92596299112661746887e-08;
  final iy = _hi(y) & 0x7fffffff;
  var ix = _hi(x) & 0x7fffffff;
  var ax = x;
  double t1;
  double t2;
  if (iy > 0x41e00000) {
    final hy = _hi(y);
    if (iy > 0x43f00000) {
      if (ix <= 0x3fefffff) return hy < 0 ? double.infinity : 0;
      if (ix >= 0x3ff00000) return hy > 0 ? double.infinity : 0;
    }
    if (ix < 0x3fefffff) return hy < 0 ? double.infinity : 0;
    if (ix > 0x3ff00000) return hy > 0 ? double.infinity : 0;
    final t = ax - 1;
    final w = (t * t) * (0.5 - t * (0.3333333333333333333333 - t * 0.25));
    final u = ivln2H * t;
    final v = t * ivln2L - w * ivln2;
    t1 = _withLo(u + v, 0);
    t2 = v - (t1 - u);
  } else {
    var n = 0;
    if (ix < 0x00100000) {
      ax *= 9007199254740992.0;
      n -= 53;
      ix = _hi(ax);
    }
    n += (ix >> 20) - 0x3ff;
    final j = ix & 0x000fffff;
    ix = j | 0x3ff00000;
    int k;
    if (j <= 0x3988E) {
      k = 0;
    } else if (j < 0xBB67A) {
      k = 1;
    } else {
      k = 0;
      n += 1;
      ix -= 0x00100000;
    }
    ax = _withHi(ax, ix);
    final bp = k == 0 ? 1.0 : 1.5;
    final dpH = k == 0 ? 0.0 : 5.84962487220764160156e-01;
    final dpL = k == 0 ? 0.0 : 1.35003920212974897128e-08;
    var u = ax - bp;
    var v = 1 / (ax + bp);
    final ss = u * v;
    final sH = _withLo(ss, 0);
    var tH = _make(((ix >> 1) | 0x20000000) + 0x00080000 + (k << 18), 0);
    var tL = ax - (tH - bp);
    final sL = v * ((u - sH * tH) - sH * tL);
    var s2 = ss * ss;
    var r =
        s2 *
        s2 *
        (l1 + s2 * (l2 + s2 * (l3 + s2 * (l4 + s2 * (l5 + s2 * l6)))));
    r += sL * (sH + ss);
    s2 = sH * sH;
    tH = _withLo(3.0 + s2 + r, 0);
    tL = r - ((tH - 3.0) - s2);
    u = sH * tH;
    v = sL * tH + tL * ss;
    final pH = _withLo(u + v, 0);
    final pL = v - (pH - u);
    final zH = cpH * pH;
    final zL = cpL * pH + pL * cp + dpL;
    final t = n.toDouble();
    t1 = _withLo(((zH + zL) + dpH) + t, 0);
    t2 = zL - (((t1 - t) - dpH) - zH);
  }
  final y1 = _withLo(y, 0);
  final pL = (y - y1) * t1 + y * t2;
  var pH = y1 * t1;
  var z = pL + pH;
  var j = _hi(z);
  final i0 = _lo(z);
  if (j >= 0x40900000) {
    if (((j - 0x40900000) | i0) != 0) return double.infinity;
    if (pL + ovt > z - pH) return double.infinity;
  } else if ((j & 0x7fffffff) >= 0x4090cc00) {
    if (((j - 0xc090cc00) | i0) != 0) return 0;
    // Reached only when z == -1075 exactly.
    if (pL <= z - pH) return 0; // coverage:ignore-line
  }
  final i = j & 0x7fffffff;
  var k = (i >> 20) - 0x3ff;
  var n = 0;
  if (i > 0x3fe00000) {
    n = j + (0x00100000 >> (k + 1));
    k = ((n & 0x7fffffff) >> 20) - 0x3ff;
    final t = _make(n & ~(0x000fffff >> k), 0);
    n = ((n & 0x000fffff) | 0x00100000) >> (20 - k);
    if (j < 0) n = -n;
    pH -= t;
  }
  final t = _withLo(pL + pH, 0);
  final u = t * lg2H;
  final v = (pL - (t - pH)) * lg2 + t * lg2L;
  z = u + v;
  final w = v - (z - u);
  final tt = z * z;
  final tt1 = z - tt * (_p1 + tt * (_p2 + tt * (_p3 + tt * (_p4 + tt * _p5))));
  final r = (z * tt1) / (tt1 - 2) - (w + z * w);
  z = 1 - (r - z);
  j = _hi(z) + (n << 20);
  if ((j >> 20) <= 0) return z * math.pow(2, n).toDouble();
  return _withHi(z, j);
}
