/** Liquidity providers: MarketMaker (layered quotes + ETF arb) and OptionsDeltaHedger. */
import { clamp } from '../core/math';
import type { MarketMakerState, OptionsDeltaHedgerState, WorldState } from '../core/types';
import { getAccount } from '../core/world';
import { cancelAllForAccount, bestAsk, bestBid } from '../market/orderbook';
import { submitOrder } from '../market/exchange';
import { etfNav, fairValue } from '../market/pricing';
import { netOptionDelta } from '../instruments/optionsMath';
import { createEtfUnits, redeemEtfUnits } from '../instruments/etf';

// ─────────────── MarketMaker: layered quotes with inventory skew (ABIDES-style) ───────────────

export function stepMarketMaker(w: WorldState, a: MarketMakerState): void {
  const acct = getAccount(w, a.accountId);
  for (const q of a.quotes) {
    const inst = w.instruments[q.instrumentId];
    const book = w.books[q.instrumentId];
    if (!inst || !book || inst.delisted || inst.halted) continue;
    cancelAllForAccount(book, acct.id, 'MM');
    let ttl = Infinity;
    if (inst.kind === 'FUTURE') ttl = inst.expiryTick - w.tick;
    const inv = acct.positions[inst.id]?.qty ?? 0;
    // A margin-called MM still quotes the side that shrinks its position
    // (a short MM keeps bidding), so the book never goes dark.
    const called = acct.status === 'LIQUIDATING';
    if (called && inv === 0) continue;
    // Never quote through another participant's best price (post-only):
    // quotes rest at the touch instead of trading into e.g. a peg floor.
    const otherBid = bestBid(book);
    const otherAsk = bestAsk(book);
    const last = book.lastPrice ?? inst.referencePrice;
    const anchor = q.anchor === 'NAV' && inst.kind === 'ETF' ? etfNav(w, inst) : q.anchor === 'FAIR' ? fairValue(w, inst) : last;
    let ref = q.anchor === 'LAST' ? last : last + (anchor - last) * q.fairWeight;
    const scale = Math.max(Math.abs(ref), q.minHalfSpread * 20, inst.tickSize * 10);
    // Skew by the excess over the neutral inventory, not by the stock the
    // dealer was seeded with (that leaned every print ~1.5% lower: a ratchet).
    q.targetInventory ??= inv;
    ref -= clamp((inv - q.targetInventory) / Math.max(1, q.maxInventory), -1, 1) * q.inventorySkew * scale;
    const half = Math.max(q.minHalfSpread, (scale * q.halfSpreadBps) / 10000, inst.tickSize);
    const step = Math.max(inst.tickSize, (scale * q.levelStepBps) / 10000);
    const withdrawing = ttl <= q.withdrawBeforeExpiry;
    for (let i = 0; i < q.levels; i++) {
      const size = q.sizePerLevel * (1 + i * 0.5);
      let bidPx = ref - half - i * step;
      let askPx = ref + half + i * step;
      if (otherAsk !== null) bidPx = Math.min(bidPx, otherAsk - inst.tickSize * (1 + i));
      if (otherBid !== null) askPx = Math.max(askPx, otherBid + inst.tickSize * (1 + i));
      // Near expiry an MM without storage will not *add* long futures exposure.
      if (inv < q.maxInventory && !(withdrawing && inv >= 0) && !(called && inv > 0))
        submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: inst.id, side: 'BUY', qty: size, price: bidPx, tag: 'MM' });
      if (inv > -q.maxInventory && !(withdrawing && inv <= 0) && !(called && inv < 0))
        submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: inst.id, side: 'SELL', qty: size, price: askPx, tag: 'MM' });
    }
  }
  for (const arb of a.etfArb) {
    const etf = w.instruments[arb.etfId];
    if (!etf || etf.kind !== 'ETF') continue;
    const nav = etfNav(w, etf);
    const book = w.books[etf.id];
    if (!book || nav <= 0) continue;
    const bid = bestBid(book);
    const ask = bestAsk(book);
    const thr = nav * (arb.thresholdBps / 10000);
    if (bid !== null && bid > nav + thr) {
      // Premium: buy basket, create units, sell ETF.
      const made = createEtfUnits(w, acct.id, etf.id, arb.maxUnitsPerTick, true);
      if (made > 0) submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: etf.id, side: 'SELL', qty: made, tag: 'AGENT' });
    } else if (ask !== null && ask < nav - thr) {
      // Discount: buy ETF, redeem, sell basket.
      const r = submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: etf.id, side: 'BUY', qty: arb.maxUnitsPerTick, tag: 'AGENT' });
      if (r.filledQty > 0) redeemEtfUnits(w, acct.id, etf.id, r.filledQty, true);
    }
  }
}

// ─────────────── OptionsDeltaHedger: Held_Shares = −Net_Option_Delta ───────────────

export function stepDeltaHedger(w: WorldState, a: OptionsDeltaHedgerState): void {
  const acct = getAccount(w, a.accountId);
  for (const uid of a.underlyingIds) {
    const inst = w.instruments[uid];
    if (!inst || inst.delisted || inst.halted) continue;
    const netDelta = netOptionDelta(w, acct.id, uid);
    a.lastNetDelta[uid] = netDelta;
    const target = -netDelta;
    const held = acct.positions[uid]?.qty ?? 0;
    const diff = target - held;
    if (Math.abs(diff) < a.rebalanceThreshold) continue;
    const qty = Math.min(Math.abs(diff), a.maxOrderPerTick);
    const side = diff > 0 ? 'BUY' : 'SELL';
    const res = submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: uid, side, qty, tag: 'HEDGE' });
    if (side === 'BUY') {
      a.hedgeVolumeBought += res.filledQty;
      w.counters.hedgeSharesBought += res.filledQty;
    } else a.hedgeVolumeSold += res.filledQty;
  }
}
