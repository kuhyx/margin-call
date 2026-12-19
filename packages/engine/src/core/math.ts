import { fdExp } from './fdmath';
export const clamp = (x: number, lo: number, hi: number): number => (x < lo ? lo : x > hi ? hi : x);

export const round = (x: number, dp = 6): number => {
  const f = 10 ** dp;
  return Math.round(x * f) / f;
};

/** Quantize a price onto the instrument's tick grid. Works for negative prices. */
export const quantize = (price: number, tickSize: number): number => round(Math.round(price / tickSize) * tickSize, 8);

/** Abramowitz-Stegun style erf-based standard normal CDF (max err ~1e-7). */
export function normCdf(x: number): number {
  const a1 = 0.254829592;
  const a2 = -0.284496736;
  const a3 = 1.421413741;
  const a4 = -1.453152027;
  const a5 = 1.061405429;
  const p = 0.3275911;
  const sign = x < 0 ? -1 : 1;
  const z = Math.abs(x) / Math.SQRT2;
  const t = 1 / (1 + p * z);
  const y = 1 - ((((a5 * t + a4) * t + a3) * t + a2) * t + a1) * t * fdExp(-z * z);
  return 0.5 * (1 + sign * y);
}

export const normPdf = (x: number): number => fdExp(-0.5 * x * x) / Math.sqrt(2 * Math.PI);

export const sum = (xs: readonly number[]): number => xs.reduce((a, b) => a + b, 0);

/** FNV-1a 32-bit hash of a string — used for save checksums & determinism checks. */
export function fnv1a(str: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h.toString(16).padStart(8, '0');
}
