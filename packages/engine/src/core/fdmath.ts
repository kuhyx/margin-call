/**
 * fdlibm `exp`, `log`, `cos` and `pow`, op for op the same as the Flutter app's
 * `lib/engine/core/fdmath.dart`. JS engines and platform math libraries differ
 * in the last bit, and a chaotic market simulation turns that into a different
 * game within a few hundred ticks. With these, a seed plays out identically in
 * Node, every browser and the Dart port.
 */
const buf = new DataView(new ArrayBuffer(8));

const hiWord = (x: number): number => {
  buf.setFloat64(0, x);
  return buf.getInt32(0);
};
const loWord = (x: number): number => {
  buf.setFloat64(0, x);
  return buf.getUint32(4);
};
const make = (hi: number, lo: number): number => {
  buf.setInt32(0, hi | 0);
  buf.setUint32(4, lo >>> 0);
  return buf.getFloat64(0);
};
const withLo = (x: number, lo: number): number => make(hiWord(x), lo);
const withHi = (x: number, hi: number): number => make(hi, loWord(x));
const trunc32 = (x: number): number => Math.trunc(x);

const LN2_HI = 6.9314718036912381649e-1;
const LN2_LO = 1.90821492927058770002e-10;
const P1 = 1.66666666666666019037e-1;
const P2 = -2.77777777770155933842e-3;
const P3 = 6.61375632143793436117e-5;
const P4 = -1.6533902205465251539e-6;
const P5 = 4.13813679705723846039e-8;
const TWOM1000 = 9.3326361850321887899e-302;

/** fdlibm `__ieee754_exp`. */
export function fdExp(xIn: number): number {
  let x = xIn;
  let hi = 0;
  let lo = 0;
  let k = 0;
  let hx = hiWord(x);
  const xsb = (hx >> 31) & 1;
  hx &= 0x7fffffff;
  if (hx >= 0x40862e42) {
    if (Number.isNaN(x)) return x;
    if (x === Infinity) return x;
    if (x === -Infinity) return 0;
    if (x > 7.09782712893383973096e2) return Infinity;
    if (x < -7.4513321910194110842e2) return 0;
  }
  if (x === 1.0) return 2.71828182845904523536;
  if (hx > 0x3fd62e42) {
    if (hx < 0x3ff0a2b2) {
      hi = x - (xsb === 0 ? LN2_HI : -LN2_HI);
      lo = xsb === 0 ? LN2_LO : -LN2_LO;
      k = 1 - xsb - xsb;
    } else {
      k = trunc32(1.442695040888963387 * x + (xsb === 0 ? 0.5 : -0.5));
      const t = k;
      hi = x - t * LN2_HI;
      lo = t * LN2_LO;
    }
    x = hi - lo;
  } else if (hx < 0x3e300000) {
    return 1 + x;
  }
  const t = x * x;
  const twopk = k >= -1021 ? make(0x3ff00000 + k * 0x100000, 0) : make(0x3ff00000 + (k + 1000) * 0x100000, 0);
  const c = x - t * (P1 + t * (P2 + t * (P3 + t * (P4 + t * P5))));
  if (k === 0) return 1 - ((x * c) / (c - 2.0) - x);
  const y = 1 - (lo - (x * c) / (2.0 - c) - hi);
  if (k >= -1021) {
    if (k === 1024) return y * 2.0 * 8.98846567431158e307;
    return y * twopk;
  }
  return y * twopk * TWOM1000;
}

/** fdlibm `__ieee754_log`. */
export function fdLog(xIn: number): number {
  const Lg1 = 6.66666666666673513e-1;
  const Lg2 = 3.999999999940941908e-1;
  const Lg3 = 2.857142874366239149e-1;
  const Lg4 = 2.222219843214978396e-1;
  const Lg5 = 1.818357216161805012e-1;
  const Lg6 = 1.531383769920937332e-1;
  const Lg7 = 1.479819860511658591e-1;
  let x = xIn;
  let hx = hiWord(x);
  const lx = loWord(x);
  let k = 0;
  if (hx < 0x00100000) {
    if (((hx & 0x7fffffff) | lx) === 0) return -Infinity;
    if (hx < 0) return NaN;
    k -= 54;
    x *= 1.8014398509481984e16;
    hx = hiWord(x);
  }
  if (hx >= 0x7ff00000) return x + x;
  k += (hx >> 20) - 1023;
  hx &= 0x000fffff;
  let i = (hx + 0x95f64) & 0x100000;
  x = withHi(x, hx | (i ^ 0x3ff00000));
  k += i >> 20;
  const f = x - 1.0;
  const dk = k;
  if ((0x000fffff & (2 + hx)) < 3) {
    if (f === 0) return k === 0 ? 0 : dk * LN2_HI + dk * LN2_LO;
    const R = f * f * (0.5 - 0.33333333333333333 * f);
    return k === 0 ? f - R : dk * LN2_HI - (R - dk * LN2_LO - f);
  }
  const s = f / (2.0 + f);
  const z = s * s;
  i = hx - 0x6147a;
  const w = z * z;
  const j = 0x6b851 - hx;
  const t1 = w * (Lg2 + w * (Lg4 + w * Lg6));
  const t2 = z * (Lg1 + w * (Lg3 + w * (Lg5 + w * Lg7)));
  i |= j;
  const R = t2 + t1;
  if (i > 0) {
    const hfsq = 0.5 * f * f;
    return k === 0 ? f - (hfsq - s * (hfsq + R)) : dk * LN2_HI - (hfsq - (s * (hfsq + R) + dk * LN2_LO) - f);
  }
  return k === 0 ? f - s * (f - R) : dk * LN2_HI - (s * (f - R) - dk * LN2_LO - f);
}

function kernelCos(x: number, y: number): number {
  const C1 = 4.16666666666666019037e-2;
  const C2 = -1.38888888888741095749e-3;
  const C3 = 2.48015872894767294178e-5;
  const C4 = -2.75573143513906633035e-7;
  const C5 = 2.0875723212981748279e-9;
  const C6 = -1.13596475577881948265e-11;
  const z = x * x;
  let w = z * z;
  const r = z * (C1 + z * (C2 + z * C3)) + w * w * (C4 + z * (C5 + z * C6));
  const hz = 0.5 * z;
  w = 1 - hz;
  return w + (1 - w - hz + (z * r - x * y));
}

function kernelSin(x: number, y: number): number {
  const S1 = -1.66666666666666324348e-1;
  const S2 = 8.33333333332248946124e-3;
  const S3 = -1.98412698298579493134e-4;
  const S4 = 2.75573137070700676789e-6;
  const S5 = -2.50507602534068634195e-8;
  const S6 = 1.58969099521155010221e-10;
  const z = x * x;
  const w = z * z;
  const r = S2 + z * (S3 + z * S4) + z * w * (S5 + z * S6);
  const v = z * x;
  return x - (z * (0.5 * y - v * r) - y - v * S1);
}

function cosQuadrant(n: number, y0: number, y1: number): number {
  switch (n & 3) {
    case 0:
      return kernelCos(y0, y1);
    case 1:
      return -kernelSin(y0, y1);
    case 2:
      return -kernelCos(y0, y1);
    default:
      return kernelSin(y0, y1);
  }
}

/** fdlibm's special-cased reduction for |x| <= 9*pi/4 (null: use the medium path). */
function smallReduce(x: number, ix: number): [number, number, number] | null {
  const pio2_1 = 1.57079632673412561417;
  const pio2_1t = 6.07710050650619224932e-11;
  if (ix > 0x401c463b) return null;
  let k: number;
  if (ix <= 0x400f6a7a) {
    if ((ix & 0xfffff) === 0x921fb) return null;
    k = ix <= 0x4002d97c ? 1 : 2;
  } else if (ix <= 0x4015fdbc) {
    if (ix === 0x4012d97c) return null;
    k = 3;
  } else {
    if (ix === 0x401921fb) return null;
    k = 4;
  }
  if (x > 0) {
    const z = x - k * pio2_1;
    const y0 = z - k * pio2_1t;
    return [k, y0, z - y0 - k * pio2_1t];
  }
  const z = x + k * pio2_1;
  const y0 = z + k * pio2_1t;
  return [-k, y0, z - y0 + k * pio2_1t];
}

/**
 * fdlibm `cos` for |x| < 2^20 * pi/2 (larger arguments fall back to the
 * platform; the engine only takes the cosine of angles in [0, 2*pi)).
 */
export function fdCos(x: number): number {
  const invpio2 = 6.36619772367581382433e-1;
  const pio2_1 = 1.57079632673412561417;
  const pio2_1t = 6.07710050650619224932e-11;
  const pio2_2 = 6.0771005063039659766e-11;
  const pio2_2t = 2.02226624879595063154e-21;
  const pio2_3 = 2.0222662487111664558e-21;
  const pio2_3t = 8.47842766036889956997e-32;
  const ix = hiWord(x) & 0x7fffffff;
  if (ix <= 0x3fe921fb) {
    if (ix < 0x3e46a09e) return 1;
    return kernelCos(x, 0);
  }
  if (ix >= 0x413921fb) return Math.cos(x);
  const small = smallReduce(x, ix);
  if (small) return cosQuadrant(small[0], small[1], small[2]);
  const fn = x * invpio2 + 6755399441055744.0 - 6755399441055744.0;
  const n = trunc32(fn);
  let r = x - fn * pio2_1;
  let w = fn * pio2_1t;
  const j = ix >> 20;
  let y0 = r - w;
  let i = j - ((hiWord(y0) >> 20) & 0x7ff);
  if (i > 16) {
    let t = r;
    w = fn * pio2_2;
    r = t - w;
    w = fn * pio2_2t - (t - r - w);
    y0 = r - w;
    i = j - ((hiWord(y0) >> 20) & 0x7ff);
    if (i > 49) {
      t = r;
      w = fn * pio2_3;
      r = t - w;
      w = fn * pio2_3t - (t - r - w);
      y0 = r - w;
    }
  }
  return cosQuadrant(n, y0, r - y0 - w);
}

/**
 * fdlibm `__ieee754_pow` for a finite positive base (the engine raises discount
 * factors and 1 - utilization to a power). Other inputs fall back to `**`.
 */
export function fdPow(x: number, y: number): number {
  if (y === 0) return 1;
  if (x === 1) return 1;
  if (!(x > 0) || !Number.isFinite(x) || !Number.isFinite(y)) return x ** y;
  if (y === 1) return x;
  if (y === -1) return 1 / x;
  if (y === 2) return x * x;
  if (y === 3) return x * x * x;
  if (y === 4) {
    const u = x * x;
    return u * u;
  }
  if (y === 0.5) return Math.sqrt(x);
  return powGeneral(x, y);
}

function powGeneral(x: number, y: number): number {
  const L1 = 5.99999999999994648725e-1;
  const L2 = 4.28571428578550184252e-1;
  const L3 = 3.33333329818377432918e-1;
  const L4 = 2.72728123808534006489e-1;
  const L5 = 2.30660745775561754067e-1;
  const L6 = 2.06975017800338417784e-1;
  const lg2 = 6.93147180559945286227e-1;
  const lg2_h = 6.93147182464599609375e-1;
  const lg2_l = -1.90465429995776804525e-9;
  const ovt = 8.0085662595372944372e-17;
  const cp = 9.61796693925975554329e-1;
  const cp_h = 9.61796700954437255859e-1;
  const cp_l = -7.02846165095275826516e-9;
  const ivln2 = 1.442695040888963387;
  const ivln2_h = 1.44269502162933349609;
  const ivln2_l = 1.92596299112661746887e-8;
  const iy = hiWord(y) & 0x7fffffff;
  let ix = hiWord(x) & 0x7fffffff;
  let ax = x;
  let t1: number;
  let t2: number;
  if (iy > 0x41e00000) {
    const hy = hiWord(y);
    if (iy > 0x43f00000) {
      if (ix <= 0x3fefffff) return hy < 0 ? Infinity : 0;
      if (ix >= 0x3ff00000) return hy > 0 ? Infinity : 0;
    }
    if (ix < 0x3fefffff) return hy < 0 ? Infinity : 0;
    if (ix > 0x3ff00000) return hy > 0 ? Infinity : 0;
    const t = ax - 1;
    const w = t * t * (0.5 - t * (0.3333333333333333333333 - t * 0.25));
    const u = ivln2_h * t;
    const v = t * ivln2_l - w * ivln2;
    t1 = withLo(u + v, 0);
    t2 = v - (t1 - u);
  } else {
    let n = 0;
    if (ix < 0x00100000) {
      ax *= 9007199254740992.0;
      n -= 53;
      ix = hiWord(ax);
    }
    n += (ix >> 20) - 0x3ff;
    const j = ix & 0x000fffff;
    ix = j | 0x3ff00000;
    let k: number;
    if (j <= 0x3988e) {
      k = 0;
    } else if (j < 0xbb67a) {
      k = 1;
    } else {
      k = 0;
      n += 1;
      ix -= 0x00100000;
    }
    ax = withHi(ax, ix);
    const bp = k === 0 ? 1.0 : 1.5;
    const dp_h = k === 0 ? 0.0 : 5.84962487220764160156e-1;
    const dp_l = k === 0 ? 0.0 : 1.35003920212974897128e-8;
    let u = ax - bp;
    let v = 1 / (ax + bp);
    const ss = u * v;
    const s_h = withLo(ss, 0);
    let t_h = make(((ix >> 1) | 0x20000000) + 0x00080000 + (k << 18), 0);
    let t_l = ax - (t_h - bp);
    const s_l = v * (u - s_h * t_h - s_h * t_l);
    let s2 = ss * ss;
    let r = s2 * s2 * (L1 + s2 * (L2 + s2 * (L3 + s2 * (L4 + s2 * (L5 + s2 * L6)))));
    r += s_l * (s_h + ss);
    s2 = s_h * s_h;
    t_h = withLo(3.0 + s2 + r, 0);
    t_l = r - (t_h - 3.0 - s2);
    u = s_h * t_h;
    v = s_l * t_h + t_l * ss;
    const p_h = withLo(u + v, 0);
    const p_l = v - (p_h - u);
    const z_h = cp_h * p_h;
    const z_l = cp_l * p_h + p_l * cp + dp_l;
    const t = n;
    t1 = withLo(z_h + z_l + dp_h + t, 0);
    t2 = z_l - (t1 - t - dp_h - z_h);
  }
  const y1 = withLo(y, 0);
  const p_l = (y - y1) * t1 + y * t2;
  let p_h = y1 * t1;
  let z = p_l + p_h;
  let j = hiWord(z);
  const i0 = loWord(z);
  if (j >= 0x40900000) {
    if (((j - 0x40900000) | i0) !== 0) return Infinity;
    if (p_l + ovt > z - p_h) return Infinity;
  } else if ((j & 0x7fffffff) >= 0x4090cc00) {
    if (((j - 0xc090cc00) | i0) !== 0) return 0;
    if (p_l <= z - p_h) return 0;
  }
  const i = j & 0x7fffffff;
  let k = (i >> 20) - 0x3ff;
  let n = 0;
  if (i > 0x3fe00000) {
    n = j + (0x00100000 >> (k + 1));
    k = ((n & 0x7fffffff) >> 20) - 0x3ff;
    const t = make(n & ~(0x000fffff >> k), 0);
    n = ((n & 0x000fffff) | 0x00100000) >> (20 - k);
    if (j < 0) n = -n;
    p_h -= t;
  }
  const t = withLo(p_l + p_h, 0);
  const u = t * lg2_h;
  const v = (p_l - (t - p_h)) * lg2 + t * lg2_l;
  z = u + v;
  const w = v - (z - u);
  const tt = z * z;
  const tt1 = z - tt * (P1 + tt * (P2 + tt * (P3 + tt * (P4 + tt * P5))));
  const r = (z * tt1) / (tt1 - 2) - (w + z * w);
  z = 1 - (r - z);
  j = hiWord(z) + n * 0x100000;
  if (j >> 20 <= 0) return z * 2 ** n;
  return withHi(z, j);
}
