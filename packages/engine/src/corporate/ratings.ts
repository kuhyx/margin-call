/** Credit ratings: model rating from leverage/coverage (banks: capital ratio) and rating migration. */
import type { Company, CreditRating, WorldState } from '../core/types';
import { emit } from '../core/world';
import { annualInterestBurden, companyBookValueFast, companyDebt, ratingFromIndex, ratingIndex } from '../market/pricing';

export function annualEbitdaEstimate(w: WorldState, c: Company): number {
  const gap = w.economies[c.economyId]?.outputGap ?? 0;
  return c.revenueRunRate * Math.max(0, 1 + c.gdpBeta * gap) * c.ebitdaMargin;
}

/** Bank capital ratio = book equity / total assets. */
export function bankCapitalRatio(w: WorldState, c: Company): number {
  const book = companyBookValueFast(w, c);
  const acct = w.accounts[c.accountId];
  if (!acct || !c.bank) return 1;
  const assets = book + c.bank.deposits + c.bank.wholesaleFunding + otherDebt(w, c);
  return assets > 0 ? book / assets : -1;
}

function otherDebt(w: WorldState, c: Company): number {
  if (!c.bank) return companyDebt(w, c);
  return companyDebt(w, c) - c.bank.deposits - c.bank.wholesaleFunding;
}

export function modelRating(w: WorldState, c: Company): CreditRating {
  if (c.status === 'BANKRUPT') return 'D';
  if (c.bank) {
    const cap = bankCapitalRatio(w, c);
    if (cap >= 0.12) return 'AA';
    if (cap >= 0.09) return 'A';
    if (cap >= 0.06) return 'BBB';
    if (cap >= 0.04) return 'BB';
    if (cap >= 0.025) return 'B';
    if (cap >= 0.01) return 'CCC';
    if (cap > 0) return 'CC';
    return 'C';
  }
  const debt = companyDebt(w, c);
  const ebitda = annualEbitdaEstimate(w, c);
  const interest = annualInterestBurden(w, c.accountId);
  const book = companyBookValueFast(w, c);
  if (debt <= 1) return book > 0 ? 'AA' : 'B';
  const lev = ebitda > 0 ? debt / ebitda : 99;
  const cov = interest > 0 ? ebitda / interest : 99;
  let score = 0;
  score += lev < 1 ? 0 : lev < 2 ? 1 : lev < 3 ? 2 : lev < 4 ? 3 : lev < 5 ? 4 : lev < 6.5 ? 5 : lev < 9 ? 6 : 7;
  score += cov > 12 ? 0 : cov > 8 ? 1 : cov > 5 ? 2 : cov > 3 ? 3 : cov > 2 ? 4 : cov > 1.2 ? 5 : cov > 0.8 ? 6 : 7;
  if (book < 0) score += 3;
  return ratingFromIndex(score / 2);
}

export function reviewRating(w: WorldState, c: Company): void {
  const target = modelRating(w, c);
  const cur = ratingIndex(c.rating);
  const tgt = ratingIndex(target);
  if (tgt === cur) return;
  const next = ratingFromIndex(tgt > cur ? Math.min(tgt, cur + 3) : Math.max(tgt, cur - 1));
  setCompanyRating(w, c, next);
}

export function setCompanyRating(w: WorldState, c: Company, next: CreditRating): void {
  if (next === c.rating) return;
  const down = ratingIndex(next) > ratingIndex(c.rating);
  emit(w, 'RATING_CHANGE', `${c.name} ${down ? 'downgraded' : 'upgraded'} ${c.rating} → ${next}`, { companyId: c.id, from: c.rating, to: next }, down ? 'warn' : 'info');
  if (down) w.counters.ratingDowngrades += 1;
  c.rating = next;
  c.ratingHistory.push({ tick: w.tick, rating: next });
  for (const inst of Object.values(w.instruments)) if (inst.kind === 'BOND' && inst.issuerCompanyId === c.id && !inst.defaulted) inst.rating = next;
}
