/** Bankruptcy: distressed liquidation of the estate and the absolute-priority waterfall. */
import { clamp } from '../core/math';
import type { BondInstrument, Company, WorldState } from '../core/types';
import { emit, getAccount } from '../core/world';
import { bankCallLoans, markPrice } from '../market/pricing';
import { cancelAllForAccount } from '../market/orderbook';
import { triggerCds } from '../instruments/cds';
import { setCompanyRating } from './ratings';

/**
 * Chapter-7 style liquidation & absolute-priority waterfall:
 *   secured loans → senior (deposits, senior loans & bonds) → subordinated → preferred → common.
 */
export function declareBankruptcy(w: WorldState, c: Company, reason: string): void {
  if (c.status !== 'ACTIVE') return;
  const acct = getAccount(w, c.accountId);
  const sys = getAccount(w, w.systemAccountId);
  // 1) Liquidate assets at distressed prices into the estate (cash).
  let estate = Math.max(0, acct.cash);
  const shortfallCash = Math.min(0, acct.cash);
  for (const [iid, p] of Object.entries(acct.positions)) {
    const inst = w.instruments[iid];
    if (!inst || p.qty === 0) continue;
    const px = inst.kind === 'EQUITY' && !inst.listed ? inst.referencePrice : markPrice(w, iid);
    estate += p.qty * px * inst.multiplier * (p.qty > 0 ? 0.7 : 1.1);
    const sp = (sys.positions[iid] ??= { qty: 0, avgCost: px, realizedPnl: 0 });
    sp.qty += p.qty;
    if (p.qty < 0) inst.shortInterest = Math.max(0, inst.shortInterest + p.qty);
    delete acct.positions[iid];
  }
  for (const [econ, units] of Object.entries(acct.properties)) {
    estate += units * (w.propertyMarkets[econ]?.priceIndex ?? 0) * 0.6;
    delete acct.properties[econ];
  }
  if (c.bank) {
    // Call loans to margin clients are assets: transfer them to the system (recovered at 80%).
    estate += bankCallLoans(w, c.id) * 0.8;
    for (const a of Object.values(w.accounts)) if (a.margin.lenderBankCompanyId === c.id) a.margin.lenderBankCompanyId = null;
    c.bank.callLoansFunded = 0;
  }
  for (const l of Object.values(w.loans)) {
    if (l.status === 'ACTIVE' && l.lenderAccountId === acct.id) {
      estate += l.principal * 0.6;
      l.lenderAccountId = sys.id;
    }
  }
  estate += c.operatingAssets * 0.35;
  estate += shortfallCash; // unpaid liabilities already incurred
  estate = Math.max(0, estate);

  // 2) Build claims by seniority.
  type Claim = { kind: 'LOAN' | 'BOND' | 'DEPOSIT'; id: string; amount: number; tier: number };
  const claims: Claim[] = [];
  for (const l of Object.values(w.loans)) {
    if (l.status !== 'ACTIVE' || l.borrowerAccountId !== acct.id) continue;
    claims.push({ kind: 'LOAN', id: l.id, amount: l.principal, tier: l.seniority === 'SECURED' ? 0 : l.seniority === 'SENIOR' ? 1 : 2 });
  }
  for (const i of Object.values(w.instruments)) {
    if (i.kind !== 'BOND' || i.issuerCompanyId !== c.id || i.defaulted) continue;
    claims.push({ kind: 'BOND', id: i.id, amount: i.unitsOutstanding * i.face, tier: i.seniority === 'SECURED' ? 0 : i.seniority === 'SENIOR' ? 1 : 2 });
  }
  if (c.bank && c.bank.deposits + c.bank.wholesaleFunding > 0)
    claims.push({ kind: 'DEPOSIT', id: 'deposits', amount: c.bank.deposits + c.bank.wholesaleFunding, tier: 1 });

  const recovery = new Map<string, number>();
  let remaining = estate;
  for (const tier of [0, 1, 2]) {
    const inTier = claims.filter((x) => x.tier === tier);
    const total = inTier.reduce((s, x) => s + x.amount, 0);
    const pay = Math.min(remaining, total);
    for (const cl of inTier) recovery.set(cl.id, total > 0 ? pay / total : 1);
    remaining -= pay;
  }
  // 3) Distribute.
  for (const cl of claims) {
    const rr = recovery.get(cl.id) ?? 0;
    if (cl.kind === 'LOAN') {
      const l = w.loans[cl.id]!;
      const lender = w.accounts[l.lenderAccountId];
      if (lender) lender.cash += l.principal * rr;
      const lc = lender ? w.companies[w.entities[lender.ownerId]?.companyId ?? ''] : undefined;
      if (lc?.bank) lc.bank.loanLosses += l.principal * (1 - rr);
      l.status = 'DEFAULTED';
      l.principal = 0;
    } else if (cl.kind === 'BOND') {
      const b = w.instruments[cl.id] as BondInstrument;
      b.defaulted = true;
      b.recoveryRate = rr;
      b.rating = 'D';
      for (const holder of Object.values(w.accounts)) {
        const q = holder.positions[b.id]?.qty ?? 0;
        if (q !== 0) holder.cash += q * b.face * rr;
        if (q !== 0) delete holder.positions[b.id];
      }
      b.delisted = true;
      b.shortInterest = 0;
      const bb = w.books[b.id];
      if (bb) {
        bb.bids = [];
        bb.asks = [];
        bb.stops = [];
      }
    }
  }
  const seniorRr = claims.filter((x) => x.tier === 1).length > 0 ? (recovery.get(claims.find((x) => x.tier === 1)!.id) ?? 0) : remaining > 0 ? 1 : 0;
  // Preferred & common get what's left (usually nothing).
  const equityResidual = remaining;
  if (equityResidual > 0) {
    for (const holder of Object.values(w.accounts)) {
      const q = holder.positions[c.equityId]?.qty ?? 0;
      if (q > 0) holder.cash += (q / c.sharesOutstanding) * equityResidual;
    }
  }
  acct.cash = 0;
  if (c.bank) {
    c.bank.deposits = 0;
    c.bank.wholesaleFunding = 0;
  }
  c.status = 'BANKRUPT';
  c.operatingAssets = 0;
  c.revenueRunRate = 0;
  c.dividendPerShare = 0;
  setCompanyRating(w, c, 'D');
  acct.status = 'BANKRUPT';
  const eq = w.instruments[c.equityId];
  if (eq) {
    eq.delisted = true;
    eq.halted = true;
    const book = w.books[eq.id];
    if (book) {
      book.bids = [];
      book.asks = [];
      book.stops = [];
    }
    // Close out all equity positions at zero (shorts win, longs lose everything).
    for (const holder of Object.values(w.accounts)) {
      const p = holder.positions[eq.id];
      if (!p) continue;
      p.realizedPnl += p.qty * (0 - p.avgCost) * eq.multiplier;
      delete holder.positions[eq.id];
    }
    eq.shortInterest = 0;
  }
  for (const b of Object.values(w.books)) cancelAllForAccount(b, acct.id);
  w.counters.bankruptcies += 1;
  emit(w, 'BANKRUPTCY', `${c.name} files for bankruptcy (${reason}). Senior recovery ${(seniorRr * 100).toFixed(0)}%`, {
    companyId: c.id,
    reason,
    recovery: seniorRr,
  }, 'critical');
  const econ = w.economies[c.economyId];
  if (econ) econ.creditImpulse -= c.bank ? 0.06 : 0.01;
  triggerCds(w, c.id, clamp(seniorRr, 0, 1));
}
