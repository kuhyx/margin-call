/**
 * Corporate raiding toolkit. Every control action requires the actor to
 * control the company (≥50% directly or through controlled subsidiaries).
 *
 *  INCORPORATE       — new private company (shell / holding) in any jurisdiction.
 *  SET_DIVIDEND      — set quarterly DPS (or pay a special dividend now).
 *  ISSUE_DEBT        — bank loan or listed bond issued by the company.
 *  TENDER_OFFER      — offer a premium for shares; holders tender by reservation price.
 *  STRIP_ASSETS      — sell operating assets for cash at a haircut.
 *  LEVERAGED_MERGER  — shell merges into target; target assumes the shell's LBO debt.
 *  TRANSFER_CASH     — intercompany transfer (taxed per jurisdiction routing).
 */
import { TICKS_PER_YEAR } from '../core/clock';
import { clamp } from '../core/math';
import type { BondInstrument, Company, EquityInstrument, Id, Jurisdiction, WorldState } from '../core/types';
import { createCompanyRecord } from './companyFactory';
import { EngineError, emit, getAccount, getCompany, getEntity, newId } from '../core/world';
import { createBook } from '../market/orderbook';
import { transferUnits } from '../market/exchange';
import { companyBookValueFast, equityFairValue, markPrice } from '../market/pricing';
import { originateLoan } from '../instruments/credit';
import { payDividends } from './accounting';

export { createCompanyRecord, type CompanyRecordOpts } from './companyFactory';
import { controls, stakeFraction } from './ownership';
import { transferTaxRate } from './tax';

function requireControl(w: WorldState, actorEntityId: Id, companyId: Id): Company {
  const c = getCompany(w, companyId);
  if (c.status !== 'ACTIVE') throw new EngineError('INACTIVE', `${c.name} is ${c.status}`);
  if (!controls(w, actorEntityId, companyId)) throw new EngineError('NO_CONTROL', `You do not control ${c.name} (need ≥50%)`);
  return c;
}

/** Resolve an account the actor may spend from (own or controlled company). */
function requireSpender(w: WorldState, actorEntityId: Id, accountId: Id): void {
  const a = getAccount(w, accountId);
  if (a.ownerId === actorEntityId) return;
  const ent = w.entities[a.ownerId];
  if (ent?.companyId && controls(w, actorEntityId, ent.companyId)) return;
  throw new EngineError('NOT_YOUR_ACCOUNT', 'You cannot act for this account');
}

export interface IncorporateOpts {
  ownerAccountId: Id;
  name: string;
  ticker: string;
  jurisdiction: Jurisdiction;
  kind?: 'SHELL' | 'HOLDING';
  initialCapital: number;
  shares?: number;
  economyId?: Id;
}

export function incorporate(w: WorldState, actorEntityId: Id, o: IncorporateOpts): Company {
  requireSpender(w, actorEntityId, o.ownerAccountId);
  const owner = getAccount(w, o.ownerAccountId);
  if (owner.cash < o.initialCapital) throw new EngineError('NO_CASH', 'Insufficient cash to capitalize the company');
  const tax = transferTaxRate(getEntity(w, owner.ownerId).jurisdiction, o.jurisdiction);
  const n = newId(w, 'CO');
  const c = createCompanyRecord(w, {
    id: n,
    name: o.name,
    ticker: o.ticker,
    kind: o.kind ?? 'SHELL',
    jurisdiction: o.jurisdiction,
    economyId: o.economyId ?? owner.economyId,
    shares: o.shares ?? 1_000_000,
    cash: 0,
    listed: false,
    createdByPlayer: actorEntityId === w.playerEntityId,
  });
  const acct = getAccount(w, c.accountId);
  const net = o.initialCapital * (1 - tax);
  owner.cash -= o.initialCapital;
  acct.cash += net;
  w.accounts[w.systemAccountId]!.cash += o.initialCapital - net;
  const eq = w.instruments[c.equityId] as EquityInstrument;
  eq.referencePrice = net / c.sharesOutstanding;
  owner.positions[c.equityId] = { qty: c.sharesOutstanding, avgCost: eq.referencePrice, realizedPnl: 0 };
  emit(w, 'CONTROL_CHANGE', `${o.name} incorporated in ${o.jurisdiction} with ${net.toFixed(0)} capital${tax > 0 ? ` (transfer tax ${(tax * 100).toFixed(0)}%)` : ''}`, {
    companyId: c.id,
  });
  return c;
}

export function setDividend(w: WorldState, actorEntityId: Id, companyId: Id, dps: number, special = false): number {
  const c = requireControl(w, actorEntityId, companyId);
  if (dps < 0) throw new EngineError('BAD_DPS', 'Dividend must be ≥ 0');
  if (!special) {
    c.dividendPerShare = dps;
    emit(w, 'DIVIDEND', `${c.name} sets quarterly dividend to ${dps.toFixed(2)}`, { companyId: c.id, dps });
    return 0;
  }
  const prev = c.dividendPerShare;
  c.dividendPerShare = dps;
  const paid = payDividends(w, c, null);
  c.accruals.dividendsPaid += paid;
  c.dividendPerShare = prev;
  return paid;
}

export interface IssueDebtOpts {
  companyId: Id;
  amount: number;
  form: 'LOAN' | 'BOND';
  years: number;
  lenderAccountId?: Id;
  spread?: number;
  couponRate?: number;
  seniority?: 'SECURED' | 'SENIOR' | 'SUBORDINATED';
  kind?: 'COMMERCIAL' | 'LBO';
  maxDebtToEbitda?: number | null;
}

export function issueDebt(w: WorldState, actorEntityId: Id, o: IssueDebtOpts): Id {
  const c = requireControl(w, actorEntityId, o.companyId);
  if (o.form === 'LOAN') {
    const lender = o.lenderAccountId ?? defaultLender(w, c);
    const loan = originateLoan(w, {
      kind: o.kind ?? 'COMMERCIAL',
      lenderAccountId: lender,
      borrowerAccountId: c.accountId,
      principal: o.amount,
      spread: o.spread ?? 0.03,
      years: o.years,
      seniority: o.seniority ?? 'SENIOR',
      covenants: { maxDebtToEbitda: o.maxDebtToEbitda ?? null, minInterestCoverage: null },
      economyId: c.economyId,
    });
    emit(w, 'INFO', `${c.name} borrows ${o.amount.toFixed(0)} (${o.kind ?? 'COMMERCIAL'} loan, r_base + ${((o.spread ?? 0.03) * 100).toFixed(1)}%)`, { companyId: c.id });
    return loan.id;
  }
  // Bond issue: sold to the system (dispersed bond investors) at par; listed for trading.
  const id = `BD:${c.ticker}:${w.tick}`;
  const face = 100;
  const units = Math.round(o.amount / face);
  const bond: BondInstrument = {
    id,
    kind: 'BOND',
    symbol: `${c.ticker} ${(((o.couponRate ?? 0.07) * 100).toFixed(2))}% ${w.startYear + Math.floor((w.tick + o.years * TICKS_PER_YEAR) / TICKS_PER_YEAR)}`,
    name: `${c.name} bond`,
    economyId: c.economyId,
    tickSize: 0.01,
    multiplier: 1,
    listed: true,
    shortable: true,
    borrowSpread: 0.005,
    maxShortInterest: 0.5,
    shortInterest: 0,
    referencePrice: face,
    halted: false,
    delisted: false,
    issuerCompanyId: c.id,
    issuerAccountId: c.accountId,
    face,
    couponRate: o.couponRate ?? 0.07,
    issueTick: w.tick,
    maturityTick: w.tick + Math.round(o.years * TICKS_PER_YEAR),
    unitsOutstanding: units,
    seniority: o.seniority ?? 'SENIOR',
    covenants: { maxDebtToEbitda: o.maxDebtToEbitda ?? null, minInterestCoverage: null },
    rating: c.rating,
    defaulted: false,
    recoveryRate: null,
  };
  w.instruments[id] = bond;
  w.books[id] = createBook(id);
  const sys = getAccount(w, w.systemAccountId);
  sys.positions[id] = { qty: units, avgCost: face, realizedPnl: 0 };
  sys.cash -= units * face;
  getAccount(w, c.accountId).cash += units * face;
  emit(w, 'INFO', `${c.name} issues ${units} bonds (${bond.symbol})`, { companyId: c.id, instrumentId: id });
  return id;
}

function defaultLender(w: WorldState, c: Company): Id {
  for (const b of Object.values(w.companies)) if (b.kind === 'BANK' && b.status === 'ACTIVE' && b.economyId === c.economyId) return b.accountId;
  return w.systemAccountId;
}

export interface TenderResult {
  sharesAcquired: number;
  cost: number;
  finalStake: number;
  controlAchieved: boolean;
}

/**
 * Tender offer at `price` for up to `maxShares`. The public float tenders when
 * the premium over the (fair, market) reference exceeds its reservation premium,
 * which is spread uniformly across `tenderPremiumRange`. AI funds tender if the
 * price exceeds their believed fair value.
 */
export function tenderOffer(
  w: WorldState,
  actorEntityId: Id,
  o: { bidderAccountId: Id; targetCompanyId: Id; price: number; maxShares: number },
): TenderResult {
  requireSpender(w, actorEntityId, o.bidderAccountId);
  const t = getCompany(w, o.targetCompanyId);
  if (t.status !== 'ACTIVE') throw new EngineError('INACTIVE', 'Target not active');
  const bidder = getAccount(w, o.bidderAccountId);
  const eq = w.instruments[t.equityId]!;
  const ref = Math.max(markPrice(w, eq.id), 1e-9);
  const premium = o.price / ref - 1;
  const [lo, hi] = t.tenderPremiumRange;
  const tenderFraction = clamp((premium - lo) / Math.max(1e-9, hi - lo), 0, 1);
  let wanted = Math.min(o.maxShares, Math.floor(bidder.cash / o.price));
  let acquired = 0;
  const holders = Object.values(w.accounts)
    .filter((a) => a.id !== bidder.id && a.ownerId !== actorEntityId && (a.positions[eq.id]?.qty ?? 0) > 0)
    .sort((a, b) => a.id.localeCompare(b.id));
  for (const h of holders) {
    if (wanted <= 0) break;
    const held = h.positions[eq.id]!.qty;
    const isAgent = w.entities[h.ownerId]?.kind === 'AGENT';
    const fv = equityFairValue(w, t);
    const willing = h.id === t.publicFloatAccountId || !isAgent ? held * tenderFraction : o.price >= fv * 1.05 ? held : 0;
    const q = Math.floor(Math.min(willing, wanted));
    if (q <= 0) continue;
    transferUnits(w, eq.id, h.id, bidder.id, q, o.price);
    acquired += q;
    wanted -= q;
  }
  const finalStake = stakeFraction(w, bidder.ownerId, t.id);
  const control = controls(w, actorEntityId, t.id);
  emit(w, 'TENDER_OFFER', `${bidder.name} tender @ ${o.price.toFixed(2)} (+${(premium * 100).toFixed(0)}%) for ${t.name}: ${acquired.toFixed(0)} shares, stake ${(finalStake * 100).toFixed(1)}%`, {
    companyId: t.id,
    acquired,
    stake: finalStake,
  });
  if (control) emit(w, 'CONTROL_CHANGE', `${w.entities[actorEntityId]?.name ?? actorEntityId} takes control of ${t.name}`, { companyId: t.id }, 'warn');
  return { sharesAcquired: acquired, cost: acquired * o.price, finalStake, controlAchieved: control };
}

export function stripAssets(w: WorldState, actorEntityId: Id, companyId: Id, fraction: number, haircut = 0.2): number {
  const c = requireControl(w, actorEntityId, companyId);
  const f = clamp(fraction, 0, 1);
  const sold = c.operatingAssets * f;
  const proceeds = sold * (1 - haircut);
  const lostRevenue = c.revenueRunRate * f;
  c.operatingAssets -= sold;
  c.revenueRunRate -= lostRevenue;
  getAccount(w, c.accountId).cash += proceeds;
  getAccount(w, w.systemAccountId).cash -= proceeds;
  // Book loss on the haircut.
  c.accruals.otherIncome -= sold - proceeds;
  emit(w, 'INFO', `${c.name} strips ${(f * 100).toFixed(0)}% of operating assets for ${proceeds.toFixed(0)}`, { companyId: c.id, proceeds });
  return proceeds;
}

export interface MergerResult {
  debtTransferred: number;
  cashTransferred: number;
  sharesDistributed: number;
}

/**
 * Leveraged merger: shell (≥50% owner of target) merges into target.
 *  - all shell loans/bonds are assumed by the target (debt push-down);
 *  - the shell's other assets move to the target;
 *  - target shares held by the shell pass to the shell's own shareholders;
 *  - the shell is dissolved.
 */
export function leveragedMerger(w: WorldState, actorEntityId: Id, shellCompanyId: Id, targetCompanyId: Id): MergerResult {
  const shell = requireControl(w, actorEntityId, shellCompanyId);
  const target = requireControl(w, actorEntityId, targetCompanyId);
  if (shell.id === target.id) throw new EngineError('SAME', 'Cannot merge a company into itself');
  const shellAcct = getAccount(w, shell.accountId);
  const targetAcct = getAccount(w, target.accountId);
  const shellStake = (shellAcct.positions[target.equityId]?.qty ?? 0) / target.sharesOutstanding;
  if (shellStake < 0.5) throw new EngineError('NEED_MAJORITY', 'Shell must directly own ≥50% of the target');
  let debt = 0;
  for (const l of Object.values(w.loans)) {
    if (l.status === 'ACTIVE' && l.borrowerAccountId === shellAcct.id) {
      l.borrowerAccountId = targetAcct.id;
      debt += l.principal;
    }
  }
  for (const i of Object.values(w.instruments)) {
    if (i.kind === 'BOND' && i.issuerAccountId === shellAcct.id && !i.delisted) {
      i.issuerAccountId = targetAcct.id;
      i.issuerCompanyId = target.id;
      debt += i.unitsOutstanding * i.face;
    }
  }
  const cash = shellAcct.cash;
  targetAcct.cash += cash;
  shellAcct.cash = 0;
  // Target shares held by the shell → distributed to shell shareholders pro-rata.
  const targetShares = shellAcct.positions[target.equityId]!.qty;
  const shellEq = w.instruments[shell.equityId]!;
  const owners = Object.values(w.accounts).filter((a) => a.id !== shellAcct.id && (a.positions[shellEq.id]?.qty ?? 0) > 0);
  const avg = shellAcct.positions[target.equityId]!.avgCost;
  delete shellAcct.positions[target.equityId];
  for (const o of owners) {
    const frac = o.positions[shellEq.id]!.qty / shell.sharesOutstanding;
    const p = (o.positions[target.equityId] ??= { qty: 0, avgCost: avg, realizedPnl: 0 });
    const add = targetShares * frac;
    p.avgCost = (p.avgCost * p.qty + avg * add) / (p.qty + add);
    p.qty += add;
    delete o.positions[shellEq.id];
  }
  for (const [iid, p] of Object.entries(shellAcct.positions)) {
    const tp = (targetAcct.positions[iid] ??= { qty: 0, avgCost: p.avgCost, realizedPnl: 0 });
    tp.qty += p.qty;
    delete shellAcct.positions[iid];
  }
  target.taxLossCarryforward += shell.taxLossCarryforward;
  shell.status = 'MERGED';
  shellAcct.status = 'BANKRUPT';
  const eq = w.instruments[shell.equityId];
  if (eq) eq.delisted = true;
  emit(w, 'MERGER', `${shell.name} merged into ${target.name}: ${debt.toFixed(0)} of LBO debt pushed down onto the target`, {
    shellId: shell.id,
    targetId: target.id,
    debt,
  }, 'warn');
  return { debtTransferred: debt, cashTransferred: cash, sharesDistributed: targetShares };
}

/** Intercompany cash transfer (upstream dividend-like). Applies routing taxes. */
export function transferCash(w: WorldState, actorEntityId: Id, fromAccountId: Id, toAccountId: Id, amount: number): { net: number; tax: number } {
  requireSpender(w, actorEntityId, fromAccountId);
  requireSpender(w, actorEntityId, toAccountId);
  const from = getAccount(w, fromAccountId);
  const to = getAccount(w, toAccountId);
  if (amount <= 0 || from.cash < amount) throw new EngineError('NO_CASH', 'Insufficient cash');
  const fj = getEntity(w, from.ownerId).jurisdiction;
  const tj = getEntity(w, to.ownerId).jurisdiction;
  const rate = transferTaxRate(fj, tj);
  const tax = amount * rate;
  from.cash -= amount;
  to.cash += amount - tax;
  getAccount(w, w.systemAccountId).cash += tax;
  from.stats.taxesPaid += tax;
  if (tax > 0) emit(w, 'TAX', `Punitive ${(rate * 100).toFixed(0)}% transfer tax on ${fj} → ${tj} transfer: ${tax.toFixed(0)}`, { tax });
  return { net: amount - tax, tax };
}

export function bookValuePerShare(w: WorldState, c: Company): number {
  return companyBookValueFast(w, c) / Math.max(1, c.sharesOutstanding);
}
