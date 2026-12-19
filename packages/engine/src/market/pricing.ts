/**
 * Marks & fair values. Marks always come from the order book (last trade
 * clamped into the current spread); fair values are what fundamental agents
 * *believe* — they influence prices only through the orders agents submit.
 */
import { TICKS_PER_QUARTER, TICKS_PER_YEAR } from '../core/clock';
import { clamp } from '../core/math';
import type {
  BondInstrument,
  Company,
  CreditRating,
  EtfInstrument,
  FutureInstrument,
  Id,
  Instrument,
  MbsInstrument,
  WorldState,
} from '../core/types';
import { RATINGS } from '../core/types';
import { bestAsk, bestBid } from './orderbook';
import { fdExp, fdPow } from '../core/fdmath';

/** Annual credit spread over the risk-free rate by rating. */
export const RATING_SPREAD: Record<CreditRating, number> = {
  AAA: 0.004,
  AA: 0.006,
  A: 0.009,
  BBB: 0.016,
  BB: 0.03,
  B: 0.05,
  CCC: 0.1,
  CC: 0.18,
  C: 0.28,
  D: 0.6,
};

/** CDS running spread quotes (bps / yr) by rating. */
export const RATING_CDS_BPS: Record<CreditRating, number> = {
  AAA: 15,
  AA: 30,
  A: 60,
  BBB: 130,
  BB: 280,
  B: 520,
  CCC: 1000,
  CC: 2000,
  C: 3500,
  D: 9000,
};

export const ratingIndex = (r: CreditRating): number => RATINGS.indexOf(r);
export const ratingFromIndex = (i: number): CreditRating => RATINGS[clamp(Math.round(i), 0, RATINGS.length - 1)] as CreditRating;
export const isInvestmentGrade = (r: CreditRating): boolean => ratingIndex(r) <= ratingIndex('BBB');

export function markPrice(w: WorldState, instrumentId: Id): number {
  const inst = w.instruments[instrumentId];
  if (!inst) return 0;
  if (inst.delisted) return delistedValue(w, inst);
  const book = w.books[instrumentId];
  if (!book) return inst.referencePrice;
  const last = book.lastPrice ?? inst.referencePrice;
  const b = bestBid(book);
  const a = bestAsk(book);
  if (b !== null && a !== null && a >= b) return clamp(last, b, a);
  return last;
}

function delistedValue(w: WorldState, inst: Instrument): number {
  if (inst.kind === 'BOND') return inst.defaulted ? 0 : inst.face;
  if (inst.kind === 'FUTURE') return inst.finalSettlementPrice ?? 0;
  if (inst.kind === 'EQUITY') {
    const c = w.companies[inst.companyId];
    // Private (unlisted) shells are marked at book value per share.
    if (c && c.status === 'ACTIVE') return inst.referencePrice;
  }
  return 0;
}

export function riskFreeRate(w: WorldState, economyId: Id): number {
  return w.economies[economyId]?.baseRate ?? 0.03;
}

/** YTM-based clean price per unit of a bond (units are quoted per 100 face). */
export function bondFairPrice(w: WorldState, b: BondInstrument, ratingOverride?: CreditRating): number {
  const rating = ratingOverride ?? b.rating;
  if (b.defaulted || rating === 'D') return b.face * (b.recoveryRate ?? 0.35);
  const ticksLeft = Math.max(0, b.maturityTick - w.tick);
  const years = ticksLeft / TICKS_PER_YEAR;
  const termPremium = Math.min(0.015, 0.0025 * years);
  const ytm = Math.max(0.0005, riskFreeRate(w, b.economyId) + termPremium + RATING_SPREAD[rating]);
  return bondPriceFromYield(b.face, b.couponRate, years, ytm);
}

export function bondPriceFromYield(face: number, couponRate: number, years: number, ytm: number): number {
  const periods = Math.max(0, Math.ceil(years * 4 - 1e-9));
  const c = (face * couponRate) / 4;
  const y = ytm / 4;
  if (periods === 0) return face;
  let pv = 0;
  for (let i = 1; i <= periods; i++) pv += c / fdPow(1 + y, i);
  pv += face / fdPow(1 + y, periods);
  return pv;
}

/** Solve for YTM given a price (bisection). */
export function bondYield(face: number, couponRate: number, years: number, price: number): number {
  if (price <= 0) return 9.99;
  let lo = -0.05;
  let hi = 5;
  for (let i = 0; i < 80; i++) {
    const mid = (lo + hi) / 2;
    if (bondPriceFromYield(face, couponRate, years, mid) > price) lo = mid;
    else hi = mid;
  }
  return (lo + hi) / 2;
}

/** Fraction of the company's annual earnings power: EBIT run-rate minus interest, after tax. */
export function companyEarningsRunRate(w: WorldState, c: Company): number {
  const econ = w.economies[c.economyId];
  const gap = econ?.outputGap ?? 0;
  const revenue = c.revenueRunRate * (1 + c.gdpBeta * gap);
  const ebit = revenue * c.ebitdaMargin - c.operatingAssets * c.depreciationRate;
  const interest = annualInterestBurden(w, c.accountId);
  const ebt = ebit - interest;
  const taxRate = c.jurisdiction === 'ONSHORE_HIGH_TAX' ? 0.25 : 0;
  return ebt > 0 ? ebt * (1 - taxRate) : ebt;
}

export function annualInterestBurden(w: WorldState, accountId: Id): number {
  let total = 0;
  for (const loan of Object.values(w.loans)) {
    if (loan.status !== 'ACTIVE' || loan.borrowerAccountId !== accountId) continue;
    const rate = loan.rateType === 'VARIABLE' ? riskFreeRate(w, loan.economyId) + loan.spread : loan.fixedRate;
    total += loan.principal * rate;
  }
  for (const inst of Object.values(w.instruments)) {
    if (inst.kind === 'BOND' && inst.issuerAccountId === accountId && !inst.defaulted && !inst.delisted)
      total += inst.unitsOutstanding * inst.face * inst.couponRate;
  }
  return total;
}

export function companyDebt(w: WorldState, c: Company): number {
  let debt = 0;
  for (const loan of Object.values(w.loans))
    if (loan.status === 'ACTIVE' && loan.borrowerAccountId === c.accountId) debt += loan.principal;
  for (const inst of Object.values(w.instruments))
    if (inst.kind === 'BOND' && inst.issuerAccountId === c.accountId && !inst.defaulted && !inst.delisted)
      debt += inst.unitsOutstanding * inst.face;
  if (c.bank) debt += c.bank.deposits + c.bank.wholesaleFunding;
  return debt;
}

/** Fundamental equity value per share (earnings capitalization with a book-value floor). */
export function equityFairValue(w: WorldState, c: Company): number {
  if (c.status !== 'ACTIVE') return 0;
  const eq = w.instruments[c.equityId];
  const shares = Math.max(1, c.sharesOutstanding);
  const r = riskFreeRate(w, c.economyId) + w.config.equityRiskPremium + RATING_SPREAD[c.rating];
  if (c.kind === 'BANK' || c.kind === 'HOLDING' || c.kind === 'SHELL' || c.kind === 'INSURER') {
    // Book-value driven for financials (book computed by caller-provided helper to avoid cycles)
    const book = companyBookValueFast(w, c);
    return Math.max(0, book / shares) * (c.kind === 'BANK' ? 1.1 : 1.0);
  }
  const earnings = companyEarningsRunRate(w, c);
  const g = Math.min(c.revenueGrowth, r - 0.03);
  const capitalized = earnings / Math.max(0.03, r - g);
  const book = companyBookValueFast(w, c);
  const value = Math.max(capitalized, 0.4 * book, 0);
  return value / shares || (eq ? eq.referencePrice * 0.1 : 0);
}

/**
 * Lightweight book value used by valuation (cash + operating assets + securities
 * at mark − debt − bank liabilities). Ignores nested equity-method subtleties.
 */
export function companyBookValueFast(w: WorldState, c: Company): number {
  const acct = w.accounts[c.accountId];
  if (!acct) return 0;
  let assets = acct.cash + c.operatingAssets;
  for (const [iid, p] of Object.entries(acct.positions)) {
    const inst = w.instruments[iid];
    if (!inst || p.qty === 0) continue;
    if (inst.kind === 'EQUITY' && inst.companyId === c.id) continue; // treasury shares
    const px = inst.kind === 'EQUITY' && !inst.listed ? inst.referencePrice : markPrice(w, iid);
    assets += p.qty * px * inst.multiplier;
  }
  for (const loan of Object.values(w.loans)) if (loan.status === 'ACTIVE' && loan.lenderAccountId === acct.id) assets += loan.principal;
  if (c.bank) assets += bankCallLoans(w, c.id);
  for (const [econ, units] of Object.entries(acct.properties)) assets += units * (w.propertyMarkets[econ]?.priceIndex ?? 0);
  return assets - companyDebt(w, c);
}

export function bankCallLoans(w: WorldState, bankCompanyId: Id): number {
  let total = 0;
  for (const a of Object.values(w.accounts)) if (a.margin.lenderBankCompanyId === bankCompanyId && a.cash < 0) total += -a.cash;
  return total;
}

/** Fair value of a commodity future at its expiry: spot fair drifts back to the long-run price over time. */
export function commodityFairValue(w: WorldState, fut: FutureInstrument): number {
  const c = w.commodities[fut.commodityId];
  if (!c) return fut.referencePrice;
  const util = storageUtilization(w, c.id);
  const glut = clamp((util - 0.6) / 0.4, 0, 1);
  const spotFair = c.longRunPrice * (1 - 0.75 * glut * glut);
  const horizon = Math.max(0, fut.expiryTick - w.tick);
  return c.longRunPrice - (c.longRunPrice - spotFair) * fdExp(-horizon / 480);
}

export function storageUsed(w: WorldState, commodityId: Id): number {
  const c = w.commodities[commodityId];
  if (!c) return 0;
  let used = c.industryInventory;
  for (const a of Object.values(w.accounts)) used += a.storage[commodityId]?.inventory ?? 0;
  return used;
}

export function storageUtilization(w: WorldState, commodityId: Id): number {
  const c = w.commodities[commodityId];
  if (!c || c.maxStorageCapacity <= 0) return 0;
  return clamp(storageUsed(w, commodityId) / c.maxStorageCapacity, 0, 1);
}

/** Storage_Cost_Per_Tick = C0 + k / (1 − utilization)², utilization capped just below 1. */
export function storageCostPerTick(c0: number, k: number, utilization: number): number {
  const u = clamp(utilization, 0, 0.999);
  return c0 + k / fdPow(1 - u, 2);
}

export function etfNav(w: WorldState, etf: EtfInstrument): number {
  let nav = 0;
  for (const leg of etf.basket) nav += leg.qtyPerUnit * markPrice(w, leg.instrumentId);
  return nav;
}

/** Expected-loss MBS tranche valuation. */
export function mbsTrancheExpectedLoss(w: WorldState, m: MbsInstrument): number {
  const pool = w.mortgagePools[m.poolId];
  if (!pool) return 1;
  const remainingYears = 5;
  const forwardLoss = pool.principal > 0 ? pool.defaultRate * remainingYears * (1 - pool.recoveryRate * 0.8) : 0;
  const realized = pool.cumulativeLosses / Math.max(1, pool.originalPrincipal);
  const L = realized + forwardLoss * (pool.principal / Math.max(1, pool.originalPrincipal));
  return clamp((L - m.attachment) / Math.max(1e-9, m.detachment - m.attachment), 0, 1);
}

export function mbsFairPrice(w: WorldState, m: MbsInstrument): number {
  const el = mbsTrancheExpectedLoss(w, m);
  const rate = riskFreeRate(w, m.economyId);
  const spread = RATING_SPREAD[m.rating];
  const pool = w.mortgagePools[m.poolId];
  const coupon = pool ? pool.variableShare * (rate + pool.spread) + (1 - pool.variableShare) * pool.fixedRate : rate;
  const carryAdj = clamp(1 + (coupon - rate - spread) * 3, 0.7, 1.15);
  return Math.max(0, m.currentFace * (1 - el) * carryAdj);
}

export function ratingFromExpectedLoss(el: number): CreditRating {
  if (el < 0.002) return 'AAA';
  if (el < 0.006) return 'AA';
  if (el < 0.015) return 'A';
  if (el < 0.04) return 'BBB';
  if (el < 0.08) return 'BB';
  if (el < 0.15) return 'B';
  if (el < 0.3) return 'CCC';
  if (el < 0.5) return 'CC';
  if (el < 0.95) return 'C';
  return 'D';
}

export function fairValue(w: WorldState, inst: Instrument): number {
  switch (inst.kind) {
    case 'EQUITY': {
      const c = w.companies[inst.companyId];
      return c ? equityFairValue(w, c) : inst.referencePrice;
    }
    case 'PREFERRED':
      return inst.fixedDividend / Math.max(0.02, riskFreeRate(w, inst.economyId) + 0.03);
    case 'BOND':
      return bondFairPrice(w, inst);
    case 'FUTURE':
      return commodityFairValue(w, inst);
    case 'FX_SPOT':
      return inst.pppFairValue;
    case 'MBS':
      return mbsFairPrice(w, inst);
    case 'ETF':
      return etfNav(w, inst);
  }
}

export const ticksToQuarterEnd = (tick: number): number => TICKS_PER_QUARTER - (tick % TICKS_PER_QUARTER);
