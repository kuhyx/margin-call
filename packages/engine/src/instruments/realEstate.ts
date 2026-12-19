/**
 * Real estate, mortgages and Mortgage-Backed Securities.
 *
 * Property prices are a fundamentals-driven index (rent / financing cost,
 * extrapolative momentum, foreclosure overhang) — not a random walk.
 * Mortgage pools default as payment burden rises above affordability (variable
 * rates reset with r_base) and as borrowers go into negative equity. Losses
 * flow bottom-up through MBS tranches, whose ratings follow expected loss.
 */
import { TICKS_PER_DAY, TICKS_PER_YEAR } from '../core/clock';
import { clamp } from '../core/math';
import type { CreditRating, Economy, Id, MbsInstrument, MortgagePool, PropertyMarket, WorldState } from '../core/types';
import { emit, getAccount } from '../core/world';
import { averageMortgageRate, loanRate } from '../macro/centralBank';
import { mbsTrancheExpectedLoss, ratingFromExpectedLoss, ratingIndex, ratingFromIndex } from '../market/pricing';

const DT_DAY = TICKS_PER_DAY / TICKS_PER_YEAR;

export function stepPropertyMarketDay(w: WorldState, pm: PropertyMarket, e: Economy): void {
  const mRate = averageMortgageRate(w, e);
  e.mortgageRate = mRate;
  const rent = pm.rentalYield * pm.initialPriceIndex;
  const fundamental = (rent / Math.max(0.02, mRate)) * (1 + 0.8 * e.outputGap);
  const valuationPull = 0.25 * (fundamental / pm.priceIndex - 1);
  const overhangDrag = -0.8 * (pm.foreclosureOverhang / Math.max(1, totalUnits(w, pm.economyId)));
  const annualChange = clamp(0.7 * pm.momentum + valuationPull + overhangDrag + 0.3 * e.outputGap, -0.6, 0.4);
  pm.priceIndex = Math.max(0.05 * pm.initialPriceIndex, pm.priceIndex * (1 + annualChange * DT_DAY));
  pm.momentum = 0.96 * pm.momentum + 0.04 * annualChange;
  pm.foreclosureOverhang *= 1 - 0.03;
  // Rental income to property owners (daily).
  for (const a of Object.values(w.accounts)) {
    const units = a.properties[pm.economyId];
    if (units) a.cash += units * pm.priceIndex * pm.rentalYield * DT_DAY * 0.6 + units * rent * DT_DAY * 0.4;
  }
}

function totalUnits(w: WorldState, economyId: Id): number {
  let u = 0;
  for (const p of Object.values(w.mortgagePools)) if (p.economyId === economyId) u += p.originalPrincipal / Math.max(1, p.originationPriceIndex);
  return Math.max(1, u);
}

export function poolPaymentRate(w: WorldState, p: MortgagePool): number {
  const base = w.economies[p.economyId]?.baseRate ?? 0.05;
  return p.variableShare * loanRate(base, p.spread) + (1 - p.variableShare) * p.fixedRate;
}

export function poolCurrentLtv(w: WorldState, p: MortgagePool): number {
  const pm = w.propertyMarkets[p.economyId];
  const px = pm?.priceIndex ?? p.originationPriceIndex;
  return p.originationLtv * (p.principal / Math.max(1, p.originalPrincipal)) * (p.originationPriceIndex / Math.max(1e-9, px));
}

/** Annualized default rate from payment stress, negative equity and unemployment (output gap). */
export function poolDefaultRate(w: WorldState, p: MortgagePool): number {
  const e = w.economies[p.economyId];
  const pay = poolPaymentRate(w, p);
  const rateStress = Math.max(0, pay - p.affordabilityRate);
  const ltv = poolCurrentLtv(w, p);
  const negEquity = Math.max(0, ltv - 1);
  const gapStress = Math.max(0, -(e?.outputGap ?? 0));
  const base = 0.004 + 2.5 * rateStress + 1.2 * negEquity + 0.6 * gapStress;
  return clamp(base * (p.subprime ? 3 : 1), 0, 0.9);
}

export function stepMortgagePoolDay(w: WorldState, p: MortgagePool): void {
  if (p.principal <= 1) return;
  const pm = w.propertyMarkets[p.economyId];
  const e = w.economies[p.economyId];
  p.defaultRate = poolDefaultRate(w, p);
  const defaults = p.principal * p.defaultRate * DT_DAY;
  const px = pm?.priceIndex ?? p.originationPriceIndex;
  const collateralRecovery = clamp(p.recoveryRate * (px / p.originationPriceIndex) / Math.max(0.2, p.originationLtv), 0, 0.95);
  const loss = defaults * (1 - collateralRecovery);
  const amort = p.principal * p.amortizationRate * DT_DAY;
  p.principal = Math.max(0, p.principal - defaults - amort);
  p.cumulativeDefaults += defaults;
  p.cumulativeLosses += loss;
  w.counters.mortgageDefaults += defaults;
  if (pm) pm.foreclosureOverhang += defaults / Math.max(1e-9, px);
  if (e && defaults > 0) e.creditImpulse -= (loss / Math.max(1, e.gdp)) * 0.5;
  allocatePoolCashflows(w, p, loss, amort + (defaults - loss));
  if (p.defaultRate > 0.08 && w.tick % (TICKS_PER_DAY * 5) === 0)
    emit(
      w,
      'MORTGAGE_DEFAULTS',
      `${p.name}: defaults running at ${(p.defaultRate * 100).toFixed(1)}%/yr (payment rate ${(poolPaymentRate(w, p) * 100).toFixed(1)}%, LTV ${(poolCurrentLtv(w, p) * 100).toFixed(0)}%)`,
      { poolId: p.id, defaultRate: p.defaultRate },
      'warn',
    );
}

/** Losses hit the most junior tranche first; principal returns pay down tranches pro-rata. */
function allocatePoolCashflows(w: WorldState, p: MortgagePool, loss: number, principalReturned: number): void {
  const tranches = p.trancheIds
    .map((id) => w.instruments[id])
    .filter((i): i is MbsInstrument => !!i && i.kind === 'MBS')
    .sort((a, b) => a.attachment - b.attachment);
  let remainingLoss = loss;
  for (const t of tranches) {
    if (remainingLoss <= 0) break;
    const trancheFace = t.currentFace * t.unitsOutstanding;
    const hit = Math.min(trancheFace, remainingLoss);
    remainingLoss -= hit;
    t.currentFace = Math.max(0, t.currentFace - hit / Math.max(1, t.unitsOutstanding));
  }
  const totalFace = tranches.reduce((s, t) => s + t.currentFace * t.unitsOutstanding, 0);
  if (totalFace <= 0) return;
  const sys = w.accounts[w.systemAccountId];
  for (const t of tranches) {
    const share = (t.currentFace * t.unitsOutstanding) / totalFace;
    const perUnit = (principalReturned * share) / Math.max(1, t.unitsOutstanding);
    t.currentFace = Math.max(0, t.currentFace - perUnit);
    payHolders(w, t.id, perUnit, sys?.id);
  }
}

function payHolders(w: WorldState, instrumentId: Id, perUnit: number, payerId: Id | undefined): void {
  if (perUnit === 0) return;
  for (const a of Object.values(w.accounts)) {
    const q = a.positions[instrumentId]?.qty ?? 0;
    if (q === 0) continue;
    a.cash += q * perUnit;
    if (payerId) getAccount(w, payerId).cash -= q * perUnit;
  }
}

/** Floating MBS coupons: (r_base + spread) on current face, paid every tick to holders. */
export function accrueMbsCoupons(w: WorldState): void {
  for (const inst of Object.values(w.instruments)) {
    if (inst.kind !== 'MBS' || inst.currentFace <= 0) continue;
    const r = (w.economies[inst.economyId]?.baseRate ?? 0) + inst.couponSpread;
    const perUnit = (inst.currentFace * r) / TICKS_PER_YEAR;
    for (const a of Object.values(w.accounts)) {
      const q = a.positions[inst.id]?.qty ?? 0;
      if (q === 0) continue;
      a.cash += q * perUnit;
      const ent = w.entities[a.ownerId];
      const comp = ent?.companyId ? w.companies[ent.companyId] : undefined;
      if (comp) comp.accruals.interestIncome += q * perUnit;
    }
  }
}

/** Ratings follow expected loss, falling at most `maxNotches` per review (agency lag). */
export function reviewMbsRatings(w: WorldState, maxNotches = 3): void {
  for (const inst of Object.values(w.instruments)) {
    if (inst.kind !== 'MBS') continue;
    const el = mbsTrancheExpectedLoss(w, inst);
    const model: CreditRating = inst.currentFace <= 1e-6 ? 'D' : ratingFromExpectedLoss(el);
    const cur = ratingIndex(inst.rating);
    const tgt = ratingIndex(model);
    if (tgt > cur) {
      const next = ratingFromIndex(Math.min(tgt, cur + maxNotches));
      emit(w, 'RATING_CHANGE', `${inst.symbol} downgraded ${inst.rating} → ${next} (expected loss ${(el * 100).toFixed(1)}%)`, {
        instrumentId: inst.id,
        from: inst.rating,
        to: next,
      }, 'warn');
      inst.rating = next;
      w.counters.ratingDowngrades += 1;
    }
  }
}

export function buyProperty(w: WorldState, accountId: Id, economyId: Id, units: number): number {
  const pm = w.propertyMarkets[economyId];
  if (!pm) throw new Error(`No property market in ${economyId}`);
  const acct = getAccount(w, accountId);
  const cost = units * pm.priceIndex * (1 + (units >= 0 ? pm.transactionCost : -pm.transactionCost));
  const held = acct.properties[economyId] ?? 0;
  if (units < 0 && held + units < -1e-9) throw new Error('Cannot sell more property than held');
  acct.cash -= cost;
  acct.properties[economyId] = held + units;
  if (Math.abs(acct.properties[economyId]!) < 1e-9) delete acct.properties[economyId];
  return cost;
}
