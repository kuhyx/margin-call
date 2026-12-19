/**
 * Credit Default Swaps. Protection buyer pays a running premium each tick;
 * on the reference entity's bankruptcy the seller pays Par − Recovery.
 * Naked CDS (buyer holds no reference debt) is allowed.
 */
import { TICKS_PER_YEAR } from '../core/clock';
import type { CdsContract, Id, WorldState } from '../core/types';
import { EngineError, emit, getAccount, getCompany, newId } from '../core/world';
import { RATING_CDS_BPS } from '../market/pricing';

export function cdsQuoteBps(w: WorldState, referenceCompanyId: Id): number {
  const c = w.companies[referenceCompanyId];
  if (!c || c.status !== 'ACTIVE') return 10000;
  return RATING_CDS_BPS[c.rating];
}

export function cdsDealerAccountId(w: WorldState): Id | null {
  // Default CDS writer: the first active insurer, else the first active bank.
  for (const kind of ['INSURER', 'BANK'] as const)
    for (const c of Object.values(w.companies)) if (c.kind === kind && c.status === 'ACTIVE') return c.accountId;
  return null;
}

export function buyCds(
  w: WorldState,
  opts: { buyerAccountId: Id; referenceCompanyId: Id; notional: number; years: number; sellerAccountId?: Id },
): CdsContract {
  const ref = getCompany(w, opts.referenceCompanyId);
  if (ref.status !== 'ACTIVE') throw new EngineError('REF_DEFAULTED', 'Reference entity has already defaulted');
  const sellerId = opts.sellerAccountId ?? cdsDealerAccountId(w);
  if (!sellerId) throw new EngineError('NO_CDS_DEALER', 'No CDS protection seller available');
  if (sellerId === opts.buyerAccountId) throw new EngineError('SELF_CDS', 'Cannot buy protection from yourself');
  if (sellerId === ref.accountId) throw new EngineError('WRONG_WAY', 'Reference entity cannot write protection on itself');
  getAccount(w, opts.buyerAccountId);
  const c: CdsContract = {
    id: newId(w, 'CDS'),
    buyerAccountId: opts.buyerAccountId,
    sellerAccountId: sellerId,
    referenceCompanyId: ref.id,
    notional: opts.notional,
    spreadBps: cdsQuoteBps(w, ref.id),
    startTick: w.tick,
    maturityTick: w.tick + Math.round(opts.years * TICKS_PER_YEAR),
    status: 'ACTIVE',
    premiumPaid: 0,
    payout: 0,
    recoveryRate: null,
  };
  w.cds[c.id] = c;
  return c;
}

export function accrueCdsPremiums(w: WorldState): void {
  for (const c of Object.values(w.cds)) {
    if (c.status !== 'ACTIVE') continue;
    if (w.tick >= c.maturityTick) {
      c.status = 'EXPIRED';
      continue;
    }
    const prem = (c.notional * c.spreadBps) / 10000 / TICKS_PER_YEAR;
    const buyer = w.accounts[c.buyerAccountId];
    const seller = w.accounts[c.sellerAccountId];
    if (!buyer || !seller) continue;
    buyer.cash -= prem;
    seller.cash += prem;
    c.premiumPaid += prem;
  }
}

/** Credit event: settle all CDS referencing `companyId` at Par − Recovery. */
export function triggerCds(w: WorldState, companyId: Id, recoveryRate: number): number {
  let total = 0;
  for (const c of Object.values(w.cds)) {
    if (c.status !== 'ACTIVE' || c.referenceCompanyId !== companyId) continue;
    const seller = w.accounts[c.sellerAccountId];
    const buyer = w.accounts[c.buyerAccountId];
    c.status = 'TRIGGERED';
    c.recoveryRate = recoveryRate;
    if (!seller || !buyer || seller.status === 'BANKRUPT') {
      emit(w, 'CDS_PAYOUT', `CDS ${c.id} worthless: protection seller already failed`, { contract: c.id, payout: 0 }, 'warn');
      continue;
    }
    const payout = c.notional * (1 - recoveryRate);
    seller.cash -= payout;
    buyer.cash += payout;
    buyer.stats.cdsPayoutsReceived += payout;
    c.payout = payout;
    total += payout;
    w.counters.cdsPayouts += 1;
    w.counters.cdsPayoutNotional += payout;
    const naked = !holdsReferenceDebt(w, c.buyerAccountId, companyId);
    emit(
      w,
      'CDS_PAYOUT',
      `CDS on ${w.companies[companyId]?.name ?? companyId} pays ${payout.toFixed(0)} (par − ${(recoveryRate * 100).toFixed(0)}% recovery)${naked ? ' to NAKED protection holder' : ''}`,
      { contract: c.id, payout, recoveryRate, naked, buyer: c.buyerAccountId, seller: c.sellerAccountId },
      'critical',
    );
  }
  return total;
}

/** Does the account hold any bonds or loans of the reference company? */
export function holdsReferenceDebt(w: WorldState, accountId: Id, companyId: Id): boolean {
  const acct = w.accounts[accountId];
  const comp = w.companies[companyId];
  if (!acct || !comp) return false;
  for (const [iid, p] of Object.entries(acct.positions)) {
    const inst = w.instruments[iid];
    if (inst?.kind === 'BOND' && inst.issuerAccountId === comp.accountId && p.qty > 0) return true;
  }
  for (const l of Object.values(w.loans)) if (l.lenderAccountId === accountId && l.borrowerAccountId === comp.accountId) return true;
  return false;
}

/** Buyer-side MTM ≈ (current spread − contract spread) × notional × remaining years. */
export function cdsMtm(w: WorldState, c: CdsContract): number {
  if (c.status !== 'ACTIVE') return 0;
  const years = Math.max(0, c.maturityTick - w.tick) / TICKS_PER_YEAR;
  const cur = cdsQuoteBps(w, c.referenceCompanyId);
  const pd = Math.min(1, (cur / 10000) * years);
  return Math.min(c.notional * 0.95, ((cur - c.spreadBps) / 10000) * c.notional * years * (1 - pd / 2));
}

export function cdsMtmForAccount(w: WorldState, accountId: Id): number {
  let v = 0;
  for (const c of Object.values(w.cds)) {
    if (c.status !== 'ACTIVE') continue;
    if (c.buyerAccountId === accountId) v += cdsMtm(w, c);
    else if (c.sellerAccountId === accountId) v -= cdsMtm(w, c);
  }
  return v;
}
