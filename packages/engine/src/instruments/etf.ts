/**
 * ETF creation / redemption. Authorized participants deliver the basket to the
 * sponsor in exchange for new units (creation) or the reverse (redemption).
 * With `buyBasket` the AP sources/sells the basket on the LOB at market.
 */
import type { Id, WorldState } from '../core/types';
import { EngineError, emit, getAccount, nextSeq } from '../core/world';
import { submitOrder } from '../market/exchange';
import { etfNav } from '../market/pricing';

function getEtf(w: WorldState, etfId: Id) {
  const etf = w.instruments[etfId];
  if (!etf || etf.kind !== 'ETF') throw new EngineError('NOT_ETF', `${etfId} is not an ETF`);
  return etf;
}

export function createEtfUnits(w: WorldState, apAccountId: Id, etfId: Id, units: number, buyBasket: boolean): number {
  const etf = getEtf(w, etfId);
  const ap = getAccount(w, apAccountId);
  let n = Math.floor(units / etf.creationUnit) * etf.creationUnit;
  if (n <= 0) return 0;
  if (buyBasket) {
    for (const leg of etf.basket) {
      const need = leg.qtyPerUnit * n - Math.max(0, ap.positions[leg.instrumentId]?.qty ?? 0);
      if (need > 0) submitOrder(w, { type: 'MARKET', accountId: ap.id, instrumentId: leg.instrumentId, side: 'BUY', qty: need, tag: 'AGENT' });
    }
  }
  for (const leg of etf.basket) n = Math.min(n, Math.floor(Math.max(0, ap.positions[leg.instrumentId]?.qty ?? 0) / leg.qtyPerUnit));
  n = Math.floor(n / etf.creationUnit) * etf.creationUnit;
  if (n <= 0) return 0;
  const sponsor = getAccount(w, etf.sponsorAccountId);
  for (const leg of etf.basket) {
    const q = leg.qtyPerUnit * n;
    const ap_p = ap.positions[leg.instrumentId]!;
    ap_p.qty -= q;
    const sp = (sponsor.positions[leg.instrumentId] ??= { qty: 0, avgCost: ap_p.avgCost, realizedPnl: 0 });
    sp.qty += q;
  }
  const nav = etfNav(w, etf);
  const fee = (nav * n * etf.creationFeeBps) / 10000;
  ap.cash -= fee;
  sponsor.cash += fee;
  const p = (ap.positions[etf.id] ??= { qty: 0, avgCost: nav, realizedPnl: 0 });
  p.avgCost = (p.avgCost * Math.max(0, p.qty) + nav * n) / Math.max(1, Math.max(0, p.qty) + n);
  p.qty += n;
  etf.unitsOutstanding += n;
  nextSeq(w);
  emit(w, 'ETF_CREATION', `${n} ${etf.symbol} units created at NAV ${nav.toFixed(2)}`, { etfId, units: n, nav });
  return n;
}

export function redeemEtfUnits(w: WorldState, apAccountId: Id, etfId: Id, units: number, sellBasket: boolean): number {
  const etf = getEtf(w, etfId);
  const ap = getAccount(w, apAccountId);
  const sponsor = getAccount(w, etf.sponsorAccountId);
  const held = Math.max(0, ap.positions[etf.id]?.qty ?? 0);
  const n = Math.floor(Math.min(units, held) / etf.creationUnit) * etf.creationUnit;
  if (n <= 0) return 0;
  ap.positions[etf.id]!.qty -= n;
  etf.unitsOutstanding -= n;
  for (const leg of etf.basket) {
    const q = leg.qtyPerUnit * n;
    const sp = sponsor.positions[leg.instrumentId];
    if (sp) sp.qty -= q;
    const p = (ap.positions[leg.instrumentId] ??= { qty: 0, avgCost: 0, realizedPnl: 0 });
    p.qty += q;
    if (sellBasket) submitOrder(w, { type: 'MARKET', accountId: ap.id, instrumentId: leg.instrumentId, side: 'SELL', qty: q, tag: 'AGENT' });
  }
  emit(w, 'ETF_REDEMPTION', `${n} ${etf.symbol} units redeemed`, { etfId, units: n });
  return n;
}
