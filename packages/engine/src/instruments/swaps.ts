/**
 * Interest-rate swaps (fixed-for-floating), cross-currency swaps and FX
 * forwards. Party A is: the fixed PAYER (IRS), the payer of the foreign leg
 * (CCS — i.e. short the foreign currency), or the BUYER of foreign currency
 * (FX_FORWARD). Cash flows accrue every tick.
 */
import { TICKS_PER_YEAR } from '../core/clock';
import type { Id, SwapContract, SwapKind, WorldState } from '../core/types';
import { EngineError, getAccount, newId, numeraireEconomy } from '../core/world';
import { markPrice, riskFreeRate } from '../market/pricing';

export function swapDealerAccountId(w: WorldState): Id | null {
  for (const c of Object.values(w.companies)) if (c.kind === 'BANK' && c.status === 'ACTIVE') return c.accountId;
  return null;
}

/** Covered-interest-parity forward: F = S · (1 + r_dom·T) / (1 + r_for·T). */
export function fxForwardRate(w: WorldState, fxInstrumentId: Id, years: number): number {
  const inst = w.instruments[fxInstrumentId];
  if (!inst || inst.kind !== 'FX_SPOT') throw new EngineError('NOT_FX', `${fxInstrumentId} is not an FX instrument`);
  const S = markPrice(w, fxInstrumentId);
  const rd = numeraireEconomy(w).baseRate;
  const rf = riskFreeRate(w, inst.baseEconomyId);
  return (S * (1 + rd * years)) / (1 + rf * years);
}

export function enterSwap(
  w: WorldState,
  opts: {
    kind: SwapKind;
    partyAAccountId: Id;
    partyBAccountId?: Id;
    notional: number;
    years: number;
    economyId?: Id;
    fxInstrumentId?: Id;
    fixedRate?: number;
  },
): SwapContract {
  const b = opts.partyBAccountId ?? swapDealerAccountId(w);
  if (!b) throw new EngineError('NO_SWAP_DEALER', 'No swap dealer available');
  if (b === opts.partyAAccountId) throw new EngineError('SELF_SWAP', 'Cannot swap with yourself');
  getAccount(w, opts.partyAAccountId);
  const fxId = opts.fxInstrumentId ?? null;
  let economyId = opts.economyId ?? numeraireEconomy(w).id;
  let strikeRate = 0;
  if (opts.kind !== 'IRS') {
    if (!fxId) throw new EngineError('NEED_FX', 'CCS / FX_FORWARD require an FX instrument');
    const fx = w.instruments[fxId];
    if (!fx || fx.kind !== 'FX_SPOT') throw new EngineError('NOT_FX', 'Not an FX instrument');
    economyId = fx.baseEconomyId;
    strikeRate = opts.kind === 'FX_FORWARD' ? fxForwardRate(w, fxId, opts.years) : markPrice(w, fxId);
  }
  const swap: SwapContract = {
    id: newId(w, 'SWP'),
    kind: opts.kind,
    partyAAccountId: opts.partyAAccountId,
    partyBAccountId: b,
    notional: opts.notional,
    fixedRate: opts.fixedRate ?? (opts.kind === 'IRS' ? riskFreeRate(w, economyId) + 0.001 : 0),
    economyId,
    fxInstrumentId: fxId,
    strikeRate,
    startTick: w.tick,
    maturityTick: w.tick + Math.round(opts.years * TICKS_PER_YEAR),
    status: 'ACTIVE',
    netPaidToA: 0,
  };
  w.swaps[swap.id] = swap;
  return swap;
}

/** Per-tick net cash flow to party A. */
function tickFlowToA(w: WorldState, s: SwapContract): number {
  const dt = 1 / TICKS_PER_YEAR;
  switch (s.kind) {
    case 'IRS':
      return s.notional * (riskFreeRate(w, s.economyId) - s.fixedRate) * dt;
    case 'CCS': {
      // A receives numeraire-rate on notional, pays foreign rate on foreign notional (valued at spot).
      const spot = markPrice(w, s.fxInstrumentId ?? '');
      const foreignUnits = s.notional / Math.max(1e-9, s.strikeRate);
      const rd = numeraireEconomy(w).baseRate;
      const rf = riskFreeRate(w, s.economyId);
      return (s.notional * rd - foreignUnits * spot * rf) * dt;
    }
    case 'FX_FORWARD':
      return 0;
  }
}

/** Settlement at maturity paid to A. */
function finalFlowToA(w: WorldState, s: SwapContract): number {
  const spot = markPrice(w, s.fxInstrumentId ?? '');
  const units = s.notional / Math.max(1e-9, s.strikeRate);
  if (s.kind === 'CCS') return s.notional - units * spot; // A re-buys the foreign notional at spot
  if (s.kind === 'FX_FORWARD') return units * (spot - s.strikeRate);
  return 0;
}

export function accrueSwaps(w: WorldState): void {
  for (const s of Object.values(w.swaps)) {
    if (s.status !== 'ACTIVE') continue;
    const a = w.accounts[s.partyAAccountId];
    const b = w.accounts[s.partyBAccountId];
    if (!a || !b) continue;
    let flow = tickFlowToA(w, s);
    if (w.tick >= s.maturityTick) {
      flow += finalFlowToA(w, s);
      s.status = 'MATURED';
    }
    a.cash += flow;
    b.cash -= flow;
    s.netPaidToA += flow;
  }
}

/** Mark-to-market value to party A. */
export function swapMtm(w: WorldState, s: SwapContract): number {
  if (s.status !== 'ACTIVE') return 0;
  const years = Math.max(0, s.maturityTick - w.tick) / TICKS_PER_YEAR;
  switch (s.kind) {
    case 'IRS': {
      const par = riskFreeRate(w, s.economyId);
      return s.notional * (par - s.fixedRate) * years;
    }
    case 'CCS': {
      const spot = markPrice(w, s.fxInstrumentId ?? '');
      const units = s.notional / Math.max(1e-9, s.strikeRate);
      return s.notional - units * spot;
    }
    case 'FX_FORWARD': {
      const fwd = fxForwardRate(w, s.fxInstrumentId ?? '', years);
      const units = s.notional / Math.max(1e-9, s.strikeRate);
      const df = 1 / (1 + numeraireEconomy(w).baseRate * years);
      return units * (fwd - s.strikeRate) * df;
    }
  }
}

export function swapMtmForAccount(w: WorldState, accountId: Id): number {
  let v = 0;
  for (const s of Object.values(w.swaps)) {
    if (s.status !== 'ACTIVE') continue;
    if (s.partyAAccountId === accountId) v += swapMtm(w, s);
    else if (s.partyBAccountId === accountId) v -= swapMtm(w, s);
  }
  return v;
}

/** DV01 of an IRS position to party A (value change per +1bp in floating rate). */
export function swapDv01(w: WorldState, s: SwapContract): number {
  if (s.kind !== 'IRS') return 0;
  const years = Math.max(0, s.maturityTick - w.tick) / TICKS_PER_YEAR;
  return s.notional * 0.0001 * years;
}
