/**
 * Black-Scholes-Merton pricing and Greeks.
 *
 *   C = S·N(d1) − K·e^(−rT)·N(d2)
 *   P = K·e^(−rT)·N(−d2) − S·N(−d1)
 *   d1 = (ln(S/K) + (r + σ²/2)·T) / (σ·√T),  d2 = d1 − σ·√T
 *
 * Theta is reported per year (divide by 240 for per-trading-day decay); vega
 * and rho per 1.00 change in σ / r.
 */
import { normCdf, normPdf } from '../core/math';
import type { Greeks, OptionType } from '../core/types';
import { fdExp, fdLog } from '../core/fdmath';

export interface BsInput {
  type: OptionType;
  S: number;
  K: number;
  /** Years to expiry. */
  T: number;
  r: number;
  sigma: number;
}

const MIN_T = 1e-6;

export function intrinsic(type: OptionType, S: number, K: number): number {
  return type === 'CALL' ? Math.max(0, S - K) : Math.max(0, K - S);
}

export function blackScholes(inp: BsInput): Greeks {
  const { type, K, r } = inp;
  // Underlying can be quoted at or below zero (e.g. futures). Fall back to intrinsic-like pricing.
  const S = Math.max(inp.S, 1e-9);
  const T = Math.max(inp.T, 0);
  const sigma = Math.max(inp.sigma, 1e-6);
  if (T <= MIN_T) {
    const itm = type === 'CALL' ? S > K : S < K;
    return {
      price: intrinsic(type, S, K),
      delta: itm ? (type === 'CALL' ? 1 : -1) : 0,
      gamma: 0,
      theta: 0,
      vega: 0,
      rho: 0,
    };
  }
  const sqrtT = Math.sqrt(T);
  const d1 = (fdLog(S / K) + (r + 0.5 * sigma * sigma) * T) / (sigma * sqrtT);
  const d2 = d1 - sigma * sqrtT;
  const disc = fdExp(-r * T);
  const pdf = normPdf(d1);
  const gamma = pdf / (S * sigma * sqrtT);
  const vega = S * pdf * sqrtT;
  if (type === 'CALL') {
    const Nd1 = normCdf(d1);
    const Nd2 = normCdf(d2);
    return {
      price: S * Nd1 - K * disc * Nd2,
      delta: Nd1,
      gamma,
      theta: -(S * pdf * sigma) / (2 * sqrtT) - r * K * disc * Nd2,
      vega,
      rho: K * T * disc * Nd2,
    };
  }
  const Nmd1 = normCdf(-d1);
  const Nmd2 = normCdf(-d2);
  return {
    price: K * disc * Nmd2 - S * Nmd1,
    delta: -Nmd1,
    gamma,
    theta: -(S * pdf * sigma) / (2 * sqrtT) + r * K * disc * Nmd2,
    vega,
    rho: -K * T * disc * Nmd2,
  };
}

/** Implied volatility by bisection (returns null if price outside no-arbitrage bounds). */
export function impliedVol(type: OptionType, price: number, S: number, K: number, T: number, r: number): number | null {
  const lo0 = blackScholes({ type, S, K, T, r, sigma: 0.0001 }).price;
  const hi0 = blackScholes({ type, S, K, T, r, sigma: 10 }).price;
  if (price < lo0 - 1e-9 || price > hi0 + 1e-9) return null;
  let lo = 0.0001;
  let hi = 10;
  for (let i = 0; i < 100; i++) {
    const mid = (lo + hi) / 2;
    const p = blackScholes({ type, S, K, T, r, sigma: mid }).price;
    if (p > price) hi = mid;
    else lo = mid;
  }
  return (lo + hi) / 2;
}
