/**
 * Options chains: dealer-quoted (OTC-style RFQ against the options market
 * maker), Black-Scholes priced with a demand-driven implied-vol surface, cash
 * settled at expiry. The dealer's resulting short-gamma book is what the
 * OptionsDeltaHedger hedges on the *underlying* limit order book.
 */
import { TICKS_PER_YEAR } from '../core/clock';
import { clamp } from '../core/math';
import type { Greeks, Id, OptionSeries, OptionType, Side, WorldState } from '../core/types';
import { EngineError, emit, getAccount, nextSeq } from '../core/world';
import { markPrice, riskFreeRate } from '../market/pricing';
import { blackScholes, intrinsic, type BsInput } from './blackScholes';
import { fdLog } from '../core/fdmath';

export function seriesId(underlyingId: Id, type: OptionType, strike: number, expiryTick: number): Id {
  return `OPT:${underlyingId}:${type[0]}${strike}:${expiryTick}`;
}

export function listOptionSeries(
  w: WorldState,
  underlyingId: Id,
  strikes: number[],
  expiries: number[],
  types: OptionType[] = ['CALL', 'PUT'],
  multiplier = 100,
): OptionSeries[] {
  const out: OptionSeries[] = [];
  for (const expiryTick of expiries)
    for (const strike of strikes)
      for (const type of types) {
        const id = seriesId(underlyingId, type, strike, expiryTick);
        if (w.options[id]) continue;
        const s: OptionSeries = { id, underlyingId, type, strike, expiryTick, multiplier, openInterest: 0, expired: false };
        w.options[id] = s;
        out.push(s);
      }
  return out;
}

/** Dealer implied vol: max(base, realized) + bump proportional to net customer-long open interest. */
export function impliedVolFor(w: WorldState, underlyingId: Id): number {
  const v = w.vols[underlyingId];
  if (!v) return 0.3;
  let netLong = 0;
  for (const s of Object.values(w.options)) if (s.underlyingId === underlyingId && !s.expired) netLong += s.openInterest;
  return clamp(Math.max(v.baseVol, v.realizedVol) + v.volPerContract * Math.max(0, netLong), 0.05, v.maxVol);
}

export function optionInputs(w: WorldState, s: OptionSeries, volOverride?: number): BsInput {
  const und = w.instruments[s.underlyingId];
  return {
    type: s.type,
    S: markPrice(w, s.underlyingId),
    K: s.strike,
    T: Math.max(0, s.expiryTick - w.tick) / TICKS_PER_YEAR,
    r: riskFreeRate(w, und?.economyId ?? ''),
    sigma: volOverride ?? impliedVolFor(w, s.underlyingId),
  };
}

export function optionGreeks(w: WorldState, s: OptionSeries): Greeks {
  return blackScholes(optionInputs(w, s));
}

export interface OptionQuote {
  seriesId: Id;
  bid: number;
  ask: number;
  mid: number;
  iv: number;
  greeks: Greeks;
}

export function quoteOption(w: WorldState, s: OptionSeries): OptionQuote {
  const iv = impliedVolFor(w, s.underlyingId);
  const half = w.vols[s.underlyingId]?.halfSpreadVol ?? 0.02;
  const mid = blackScholes(optionInputs(w, s, iv));
  const bid = Math.max(0, blackScholes(optionInputs(w, s, Math.max(0.01, iv - half))).price);
  const ask = Math.max(bid + 0.01, blackScholes(optionInputs(w, s, iv + half)).price);
  return { seriesId: s.id, bid, ask, mid: mid.price, iv, greeks: mid };
}

export function dealerAccountId(w: WorldState, underlyingId: Id): Id | null {
  for (const a of w.agents) if (a.kind === 'OptionsDeltaHedger' && a.underlyingIds.includes(underlyingId)) return a.accountId;
  return null;
}

export interface OptionTradeResult {
  ok: boolean;
  contracts: number;
  premiumPerContract: number;
  reason?: string;
}

/** Customer trades `contracts` of a series against the dealer at the dealer's bid/ask. */
export function tradeOption(w: WorldState, accountId: Id, sid: Id, side: Side, contracts: number): OptionTradeResult {
  const s = w.options[sid];
  if (!s) throw new EngineError('NO_SERIES', `Unknown option series ${sid}`);
  if (s.expired || s.expiryTick <= w.tick) return { ok: false, contracts: 0, premiumPerContract: 0, reason: 'Series expired' };
  const dealerId = dealerAccountId(w, s.underlyingId);
  if (!dealerId) return { ok: false, contracts: 0, premiumPerContract: 0, reason: 'No options dealer for underlying' };
  if (dealerId === accountId) return { ok: false, contracts: 0, premiumPerContract: 0, reason: 'Dealer cannot trade with itself' };
  const acct = getAccount(w, accountId);
  const dealer = getAccount(w, dealerId);
  const q = quoteOption(w, s);
  const px = side === 'BUY' ? q.ask : q.bid;
  const perContract = px * s.multiplier;
  let n = Math.floor(contracts);
  const held = acct.options[sid]?.qty ?? 0;
  if (side === 'BUY') {
    if (!acct.unlimited && perContract > 0) n = Math.min(n, Math.floor(Math.max(0, acct.cash) / perContract));
  } else {
    const closing = Math.max(0, Math.min(n, held));
    // Writing naked options requires a margin account.
    if (n > closing && !acct.margin.enabled) n = closing;
  }
  if (n <= 0) return { ok: false, contracts: 0, premiumPerContract: perContract, reason: 'Insufficient funds' };
  const dq = side === 'BUY' ? n : -n;
  acct.cash -= dq * perContract;
  dealer.cash += dq * perContract;
  bumpOption(acct, sid, dq, px);
  bumpOption(dealer, sid, -dq, px);
  s.openInterest = Math.max(0, s.openInterest + dq);
  nextSeq(w);
  return { ok: true, contracts: n, premiumPerContract: perContract };
}

function bumpOption(acct: { options: Record<Id, { seriesId: Id; qty: number; avgPremium: number }> }, sid: Id, dq: number, px: number): void {
  const op = (acct.options[sid] ??= { seriesId: sid, qty: 0, avgPremium: px });
  if (op.qty === 0 || Math.sign(op.qty) === Math.sign(dq)) {
    op.avgPremium = (op.avgPremium * Math.abs(op.qty) + px * Math.abs(dq)) / Math.abs(op.qty + dq);
  }
  op.qty += dq;
  if (op.qty === 0) delete acct.options[sid];
}

/** Net share-equivalent delta of an account's option book on one underlying. */
export function netOptionDelta(w: WorldState, accountId: Id, underlyingId: Id): number {
  const acct = w.accounts[accountId];
  if (!acct) return 0;
  let d = 0;
  for (const op of Object.values(acct.options)) {
    const s = w.options[op.seriesId];
    if (!s || s.expired || s.underlyingId !== underlyingId) continue;
    d += op.qty * s.multiplier * optionGreeks(w, s).delta;
  }
  return d;
}

export function netOptionGamma(w: WorldState, accountId: Id, underlyingId: Id): number {
  const acct = w.accounts[accountId];
  if (!acct) return 0;
  let g = 0;
  for (const op of Object.values(acct.options)) {
    const s = w.options[op.seriesId];
    if (!s || s.expired || s.underlyingId !== underlyingId) continue;
    g += op.qty * s.multiplier * optionGreeks(w, s).gamma;
  }
  return g;
}

/** Cash-settle expiring series at intrinsic value of the underlying mark. */
export function expireOptions(w: WorldState): void {
  for (const s of Object.values(w.options)) {
    if (s.expired || s.expiryTick > w.tick) continue;
    const S = markPrice(w, s.underlyingId);
    const payoff = intrinsic(s.type, S, s.strike) * s.multiplier;
    let paid = 0;
    for (const acct of Object.values(w.accounts)) {
      const op = acct.options[s.id];
      if (!op) continue;
      acct.cash += op.qty * payoff;
      if (op.qty > 0) paid += op.qty * payoff;
      delete acct.options[s.id];
    }
    s.expired = true;
    s.openInterest = 0;
    if (paid > 0)
      emit(w, 'OPTION_EXPIRY', `${s.type} ${s.strike} on ${s.underlyingId} expired in the money (paid ${paid.toFixed(0)})`, {
        seriesId: s.id,
        paid,
      });
  }
}

/** Update realized vol estimates from hourly candle closes (EWMA, annualized). */
export function updateRealizedVols(w: WorldState): void {
  for (const v of Object.values(w.vols)) {
    const c = w.candles[v.underlyingId];
    if (!c || c.length < 2) continue;
    const a = c[c.length - 1]!.close;
    const b = c[c.length - 2]!.close;
    if (a <= 0 || b <= 0) continue;
    const r = fdLog(a / b);
    const inst = r * r * TICKS_PER_YEAR;
    v.realizedVol = Math.sqrt(0.97 * v.realizedVol * v.realizedVol + 0.03 * inst);
  }
}
