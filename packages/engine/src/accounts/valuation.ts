/**
 * Account balance sheet & margin math.
 *
 *   Margin_Ratio = (Total_Assets − Total_Debt) / Total_Assets
 *
 * Total_Debt includes the negative-cash margin loan, the market value of every
 * borrowed (short) unit, written options, loans payable and negative OTC MTM.
 */
import type { Account, Id, WorldState } from '../core/types';
import { blackScholes } from '../instruments/blackScholes';
import { markPrice } from '../market/pricing';
import { optionInputs } from '../instruments/optionsMath';
import { cdsMtmForAccount } from '../instruments/cds';
import { swapMtmForAccount } from '../instruments/swaps';
import { physicalMark } from '../instruments/commodityMath';

export interface BalanceSheet {
  cash: number;
  longValue: number;
  shortLiability: number;
  optionAssets: number;
  optionLiabilities: number;
  propertyValue: number;
  inventoryValue: number;
  loansReceivable: number;
  loansPayable: number;
  otcAssets: number;
  otcLiabilities: number;
  totalAssets: number;
  totalDebt: number;
  equity: number;
  marginRatio: number;
  grossExposure: number;
}

export function balanceSheet(w: WorldState, acct: Account): BalanceSheet {
  let longValue = 0;
  let shortLiability = 0;
  for (const [iid, p] of Object.entries(acct.positions)) {
    if (p.qty === 0) continue;
    const inst = w.instruments[iid];
    if (!inst) continue;
    const px = inst.kind === 'EQUITY' && !inst.listed ? inst.referencePrice : markPrice(w, iid);
    const v = p.qty * px * inst.multiplier;
    if (v >= 0) longValue += v;
    else shortLiability += -v;
  }
  let optionAssets = 0;
  let optionLiabilities = 0;
  for (const op of Object.values(acct.options)) {
    if (op.qty === 0) continue;
    const series = w.options[op.seriesId];
    if (!series || series.expired) continue;
    const g = blackScholes(optionInputs(w, series));
    const v = op.qty * g.price * series.multiplier;
    if (v >= 0) optionAssets += v;
    else optionLiabilities += -v;
  }
  let propertyValue = 0;
  for (const [econ, units] of Object.entries(acct.properties)) propertyValue += units * (w.propertyMarkets[econ]?.priceIndex ?? 0);
  let inventoryValue = 0;
  for (const lease of Object.values(acct.storage)) inventoryValue += lease.inventory * physicalMark(w, lease.commodityId);
  let loansReceivable = 0;
  let loansPayable = 0;
  for (const loan of Object.values(w.loans)) {
    if (loan.status !== 'ACTIVE') continue;
    if (loan.lenderAccountId === acct.id) loansReceivable += loan.principal;
    if (loan.borrowerAccountId === acct.id) loansPayable += loan.principal;
  }
  const otc = cdsMtmForAccount(w, acct.id) + swapMtmForAccount(w, acct.id);
  const otcAssets = Math.max(0, otc);
  const otcLiabilities = Math.max(0, -otc);
  const cash = acct.cash;
  const totalAssets = Math.max(0, cash) + longValue + optionAssets + propertyValue + inventoryValue + loansReceivable + otcAssets;
  const totalDebt = Math.max(0, -cash) + shortLiability + optionLiabilities + loansPayable + otcLiabilities;
  const equity = totalAssets - totalDebt;
  return {
    cash,
    longValue,
    shortLiability,
    optionAssets,
    optionLiabilities,
    propertyValue,
    inventoryValue,
    loansReceivable,
    loansPayable,
    otcAssets,
    otcLiabilities,
    totalAssets,
    totalDebt,
    equity,
    marginRatio: totalAssets > 0 ? equity / totalAssets : equity >= 0 ? 1 : -1,
    grossExposure: longValue + shortLiability + optionAssets + optionLiabilities,
  };
}

export function accountEquity(w: WorldState, acct: Account): number {
  return balanceSheet(w, acct).equity;
}

/**
 * Additional gross exposure X that keeps (E)/(A+X) >= initialRatio:
 *   X <= E / initialRatio − A
 */
export function buyingPower(w: WorldState, acct: Account): number {
  const bs = balanceSheet(w, acct);
  if (!acct.margin.enabled) return Math.max(0, acct.cash);
  if (bs.equity <= 0) return 0;
  return Math.max(0, bs.equity / Math.max(0.01, acct.margin.initialRatio) - bs.totalAssets);
}

export function leverage(w: WorldState, acct: Account): number {
  const bs = balanceSheet(w, acct);
  return bs.equity > 0 ? bs.totalAssets / bs.equity : Number.POSITIVE_INFINITY;
}

export function accountsOfOwner(w: WorldState, ownerId: Id): Account[] {
  return Object.values(w.accounts).filter((a) => a.ownerId === ownerId);
}
