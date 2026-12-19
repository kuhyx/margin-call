/**
 * Quarterly corporate accounting:
 *   Revenue → EBITDA → (−D&A) EBIT → (−interest +investment income) EBT → (−tax) Net_Income
 * plus dividends (with withholding / participation exemption), bond coupons,
 * credit ratings, covenant tests and the bankruptcy waterfall.
 */
import { TICKS_PER_QUARTER } from '../core/clock';
import type { Company, IncomeStatement, QuarterAccruals, WorldState } from '../core/types';
import { emit, getAccount } from '../core/world';
import { annualInterestBurden, companyBookValueFast, companyDebt } from '../market/pricing';
import { annualEbitdaEstimate, reviewRating } from './ratings';
import { declareBankruptcy } from './bankruptcy';
import { computeCorporateTax, dividendExempt, JURISDICTIONS, withholdingRate } from './tax';
import { ownershipEdges } from './ownership';

export { annualEbitdaEstimate, bankCapitalRatio, modelRating, reviewRating, setCompanyRating } from './ratings';
export { declareBankruptcy } from './bankruptcy';

export function emptyAccruals(): QuarterAccruals {
  return {
    interestExpense: 0,
    interestIncome: 0,
    dividendIncome: 0,
    exemptDividendIncome: 0,
    realizedGains: 0,
    exemptGains: 0,
    otherIncome: 0,
    dividendsPaid: 0,
  };
}

/** Run once per quarter for every active company. */
export function runQuarterEnd(w: WorldState): void {
  const order = Object.values(w.companies).filter((c) => c.status === 'ACTIVE');
  const statements = new Map<string, IncomeStatement>();
  for (const c of order) statements.set(c.id, closeBooks(w, c));
  // Equity-method pickup (20–49.9%) after every company has closed.
  for (const e of ownershipEdges(w, 0.2)) {
    if (e.classification !== 'EQUITY_METHOD') continue;
    const owner = w.entities[e.ownerEntityId];
    const investee = statements.get(e.companyId);
    if (!owner?.companyId || !investee) continue;
    const st = statements.get(owner.companyId);
    if (!st) continue;
    const share = e.fraction * (investee.netIncome - investee.dividendsPaid);
    st.equityMethodIncome += share;
    st.netIncome += share;
  }
  for (const c of order) {
    if (c.status !== 'ACTIVE') continue;
    payDividends(w, c, statements.get(c.id)!);
  }
  for (const c of order) {
    if (c.status !== 'ACTIVE') continue;
    reviewRating(w, c);
    testCovenants(w, c);
    testSolvency(w, c);
  }
  for (const c of order) {
    const st = statements.get(c.id);
    if (!st) continue;
    c.retainedEarnings += st.netIncome - st.dividendsPaid;
    c.statements.push(st);
    if (c.statements.length > 40) c.statements.shift();
    c.accruals = emptyAccruals();
    refreshUnlistedReference(w, c);
  }
}

function closeBooks(w: WorldState, c: Company): IncomeStatement {
  const econ = w.economies[c.economyId];
  const acct = getAccount(w, c.accountId);
  const gap = econ?.outputGap ?? 0;
  const revenue = c.operatingAssets > 0 ? (c.revenueRunRate / 4) * Math.max(0, 1 + c.gdpBeta * gap) : 0;
  c.revenueRunRate *= 1 + c.revenueGrowth / 4;
  const ebitda = revenue * c.ebitdaMargin;
  const depreciation = (c.operatingAssets * c.depreciationRate) / 4; // replaced by equal maintenance capex
  const ebit = ebitda - depreciation;
  acct.cash += ebit; // operating cash flow net of maintenance capex
  const a = c.accruals;
  const rules = JURISDICTIONS[c.jurisdiction];
  const deductibleInterest = rules.interestDeductible ? a.interestExpense : 0;
  const ebt = ebit - a.interestExpense + a.interestIncome + a.dividendIncome + a.exemptDividendIncome + a.realizedGains + a.exemptGains + a.otherIncome;
  const taxableIncome =
    ebit - deductibleInterest + a.interestIncome + a.dividendIncome + a.realizedGains + a.otherIncome;
  const tc = computeCorporateTax(c.jurisdiction, taxableIncome, c.taxLossCarryforward);
  c.taxLossCarryforward = tc.newCarryforward;
  acct.cash -= tc.tax;
  acct.stats.taxesPaid += tc.tax;
  const sys = w.accounts[w.systemAccountId];
  if (sys) sys.cash += tc.tax;
  const st: IncomeStatement = {
    tick: w.tick,
    label: quarterLabel(w),
    revenue,
    ebitda,
    depreciation,
    ebit,
    interestExpense: a.interestExpense,
    interestIncome: a.interestIncome,
    dividendIncome: a.dividendIncome,
    exemptDividendIncome: a.exemptDividendIncome,
    realizedGains: a.realizedGains,
    exemptGains: a.exemptGains,
    otherIncome: a.otherIncome,
    ebt,
    equityMethodIncome: 0,
    taxableIncome,
    lossCarryforwardUsed: tc.lossUsed,
    tax: tc.tax,
    netIncome: ebt - tc.tax,
    taxShield: deductibleInterest * tc.rate,
    dividendsPaid: 0,
  };
  if (tc.tax > 0 || tc.lossUsed > 0)
    emit(w, 'TAX', `${c.name} pays ${tc.tax.toFixed(0)} tax (${c.jurisdiction}); interest shield ${st.taxShield.toFixed(0)}`, {
      companyId: c.id,
      tax: tc.tax,
      shield: st.taxShield,
      lossUsed: tc.lossUsed,
    });
  return st;
}

function quarterLabel(w: WorldState): string {
  const q = Math.floor(((w.tick - 1) % 240) / TICKS_PER_QUARTER) + 1;
  const y = w.startYear + Math.floor((w.tick - 1) / 240);
  return `${y} Q${q}`;
}

/** Pay the declared dividend to every holder (shorts pay manufactured dividends). */
export function payDividends(w: WorldState, c: Company, st: IncomeStatement | null): number {
  const acct = getAccount(w, c.accountId);
  const dps = c.dividendPerShare;
  if (dps <= 0) return 0;
  const total = dps * c.sharesOutstanding;
  if (acct.cash < total) {
    emit(w, 'DIVIDEND', `${c.name} skips its dividend (insufficient cash)`, { companyId: c.id }, 'warn');
    return 0;
  }
  const sys = getAccount(w, w.systemAccountId);
  let paid = 0;
  for (const holder of Object.values(w.accounts)) {
    if (holder.id === acct.id) continue;
    const q = holder.positions[c.equityId]?.qty ?? 0;
    if (q === 0) continue;
    const gross = q * dps;
    if (q < 0) {
      holder.cash += gross; // short pays manufactured dividend to the lender pool
      sys.cash -= gross;
      continue;
    }
    const recipient = w.entities[holder.ownerId];
    const stake = q / Math.max(1, c.sharesOutstanding);
    const wh = recipient ? withholdingRate(c.jurisdiction, recipient, stake) : 0;
    const net = gross * (1 - wh);
    acct.cash -= gross;
    holder.cash += net;
    sys.cash += gross - net;
    holder.stats.dividendsReceived += net;
    holder.stats.taxesPaid += gross - net;
    paid += gross;
    const rc = recipient?.companyId ? w.companies[recipient.companyId] : undefined;
    if (rc) {
      if (dividendExempt(rc.jurisdiction, stake)) rc.accruals.exemptDividendIncome += net;
      else rc.accruals.dividendIncome += net;
    }
  }
  // Remaining (unmodelled dispersed holders) shares are paid out of the company too.
  const modeled = Object.values(w.accounts).reduce((s, a) => s + Math.max(0, a.positions[c.equityId]?.qty ?? 0), 0);
  const residual = Math.max(0, c.sharesOutstanding - modeled) * dps;
  acct.cash -= residual;
  sys.cash += residual;
  paid += residual;
  if (st) st.dividendsPaid = paid;
  emit(w, 'DIVIDEND', `${c.name} pays ${dps.toFixed(2)}/share (${paid.toFixed(0)} total)`, { companyId: c.id, dps, paid });
  return paid;
}


export function testCovenants(w: WorldState, c: Company): void {
  const ebitda = annualEbitdaEstimate(w, c);
  const debt = companyDebt(w, c) - (c.bank ? c.bank.deposits + c.bank.wholesaleFunding : 0);
  const interest = annualInterestBurden(w, c.accountId);
  let breached = false;
  const check = (cov: { maxDebtToEbitda: number | null; minInterestCoverage: number | null }): boolean =>
    (cov.maxDebtToEbitda !== null && (ebitda <= 0 || debt / ebitda > cov.maxDebtToEbitda)) ||
    (cov.minInterestCoverage !== null && interest > 0 && ebitda / interest < cov.minInterestCoverage);
  for (const l of Object.values(w.loans)) if (l.status === 'ACTIVE' && l.borrowerAccountId === c.accountId && check(l.covenants)) breached = true;
  for (const i of Object.values(w.instruments)) if (i.kind === 'BOND' && i.issuerCompanyId === c.id && !i.defaulted && check(i.covenants)) breached = true;
  if (!breached) {
    c.covenantBreaches = 0;
    return;
  }
  c.covenantBreaches += 1;
  for (const l of Object.values(w.loans)) if (l.status === 'ACTIVE' && l.borrowerAccountId === c.accountId) l.spread += 0.02; // penalty pricing
  emit(w, 'COVENANT_BREACH', `${c.name} breaches debt covenants (${c.covenantBreaches} consecutive quarter${c.covenantBreaches > 1 ? 's' : ''})`, { companyId: c.id }, 'warn');
  if (c.covenantBreaches >= 2) {
    // Acceleration: lenders demand repayment; failure to pay = default.
    const acct = getAccount(w, c.accountId);
    const accel = Object.values(w.loans).filter((l) => l.status === 'ACTIVE' && l.borrowerAccountId === c.accountId);
    const due = accel.reduce((s, l) => s + l.principal, 0);
    if (due > 0 && acct.cash < due) declareBankruptcy(w, c, 'covenant acceleration');
  }
}

export function testSolvency(w: WorldState, c: Company): void {
  if (c.status !== 'ACTIVE') return;
  const acct = getAccount(w, c.accountId);
  const book = companyBookValueFast(w, c);
  if (c.bank) {
    if (book < 0 || acct.cash < -0.02 * c.bank.initialDeposits) declareBankruptcy(w, c, book < 0 ? 'negative capital' : 'liquidity failure');
    return;
  }
  if (acct.cash < 0 && book < 0) declareBankruptcy(w, c, 'insolvency');
  else if (acct.cash < -Math.max(1, 0.25 * c.operatingAssets)) declareBankruptcy(w, c, 'missed payments');
}


/** Unlisted shells/holdings: reference price = book value per share. */
export function refreshUnlistedReference(w: WorldState, c: Company): void {
  const eq = w.instruments[c.equityId];
  if (!eq || eq.listed) return;
  eq.referencePrice = Math.max(0, companyBookValueFast(w, c) / Math.max(1, c.sharesOutstanding));
}

/** Quarterly coupons and maturities for all bonds. */
export function bondCashflows(w: WorldState): void {
  for (const inst of Object.values(w.instruments)) {
    if (inst.kind !== 'BOND' || inst.defaulted || inst.delisted) continue;
    const issuer = w.accounts[inst.issuerAccountId];
    if (!issuer) continue;
    const mature = w.tick >= inst.maturityTick;
    const couponPerUnit = (inst.face * inst.couponRate) / 4;
    const perUnit = couponPerUnit + (mature ? inst.face : 0);
    const issuerCo = inst.issuerCompanyId ? w.companies[inst.issuerCompanyId] : undefined;
    for (const holder of Object.values(w.accounts)) {
      const q = holder.positions[inst.id]?.qty ?? 0;
      if (q === 0 || holder.id === issuer.id) continue;
      holder.cash += q * perUnit;
      const hc = w.entities[holder.ownerId]?.companyId;
      if (hc && w.companies[hc]) w.companies[hc]!.accruals.interestIncome += q * couponPerUnit;
    }
    issuer.cash -= inst.unitsOutstanding * perUnit;
    if (issuerCo) issuerCo.accruals.interestExpense += inst.unitsOutstanding * couponPerUnit;
    if (mature) {
      inst.delisted = true;
      inst.unitsOutstanding = 0;
      for (const holder of Object.values(w.accounts)) delete holder.positions[inst.id];
    }
  }
}
