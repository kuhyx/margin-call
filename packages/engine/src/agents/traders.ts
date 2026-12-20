/** Directional traders: FundamentalValueFund, MomentumChaser and NoiseTrader. */
import { TICKS_PER_DAY, TICKS_PER_QUARTER } from '../core/clock';
import { clamp } from '../core/math';
import { rand, randNormal } from '../core/rng';
import type { FundamentalValueFundState, MomentumChaserState, NoiseTraderState, WorldState } from '../core/types';
import { getAccount } from '../core/world';
import { submitOrder } from '../market/exchange';
import { fairValue, markPrice } from '../market/pricing';
import { listOptionSeries, seriesId, tradeOption } from '../instruments/optionsMath';
import { buyCds } from '../instruments/cds';

// ─────────────── FundamentalValueFund ───────────────

export function stepValueFund(w: WorldState, a: FundamentalValueFundState): void {
  const acct = getAccount(w, a.accountId);
  if (acct.status === 'LIQUIDATING') return;
  for (const t of a.targets) {
    const inst = w.instruments[t.instrumentId];
    const book = w.books[t.instrumentId];
    if (!inst || !book || inst.delisted || inst.halted) continue;
    if (w.tick % TICKS_PER_QUARTER === 0 || a.beliefs[t.instrumentId] === undefined)
      a.beliefs[t.instrumentId] = 1 + t.beliefNoise * randNormal(w.rng);
    const model = t.model === 'FIXED' ? t.fixedValue : fairValue(w, inst);
    const fv = model * (a.beliefs[t.instrumentId] ?? 1);
    const px = markPrice(w, inst.id);
    const held = acct.positions[inst.id]?.qty ?? 0;
    let target: number;
    if (inst.kind === 'FUTURE' && inst.expiryTick - w.tick <= t.closeBeforeExpiry) {
      target = 0; // no storage: must be flat before delivery
    } else {
      const mis = (fv - px) / Math.max(Math.abs(fv), 1e-9);
      if (Math.abs(mis) < t.threshold) target = held;
      else target = mis > 0 ? t.maxPosition * clamp((mis - t.threshold) / 0.1, 0, 1) : t.minPosition * clamp((-mis - t.threshold) / 0.1, 0, 1);
    }
    const diff = target - held;
    if (Math.abs(diff) < 1e-6) continue;
    const qty = Math.min(Math.abs(diff) * t.aggressiveness + 1, t.clip, Math.abs(diff));
    const side = diff > 0 ? 'BUY' : 'SELL';
    const expiring = inst.kind === 'FUTURE' && inst.expiryTick - w.tick <= t.closeBeforeExpiry;
    if (expiring) submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: inst.id, side, qty, tag: 'AGENT' });
    else {
      const edge = Math.max(inst.tickSize, Math.abs(px) * 0.002);
      submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: inst.id, side, qty, price: side === 'BUY' ? px + edge : px - edge, tag: 'AGENT' });
    }
  }
  for (const s of a.cdsStrategy) {
    if (s.bought) continue;
    const c = w.companies[s.referenceCompanyId];
    if (!c || c.status !== 'ACTIVE') continue;
    try {
      const k = buyCds(w, { buyerAccountId: acct.id, referenceCompanyId: c.id, notional: s.notional, years: 5 });
      if (k.spreadBps > s.maxSpreadBps) delete w.cds[k.id];
      else s.bought = true;
    } catch {
      /* no dealer available */
    }
  }
}

// ─────────────── MomentumChaser (retail crowd; can buy OTM calls) ───────────────

export function stepMomentum(w: WorldState, a: MomentumChaserState): void {
  const acct = getAccount(w, a.accountId);
  if (w.tick % TICKS_PER_DAY === 0) a.hype *= 1 - a.hypeDecayPerDay;
  if (acct.status === 'LIQUIDATING') return;
  for (const iid of a.instrumentIds) {
    const inst = w.instruments[iid];
    if (!inst || inst.delisted || inst.halted) continue;
    const candles = w.candles[iid] ?? [];
    const px = markPrice(w, iid);
    const past = candles.length > a.lookbackTicks ? candles[candles.length - 1 - a.lookbackTicks]!.close : (candles[0]?.close ?? px);
    const ret = past !== 0 ? (px - past) / Math.abs(past) : 0;
    const held = acct.positions[iid]?.qty ?? 0;
    const peak = Math.max(a.peakPrice[iid] ?? px, px);
    a.peakPrice[iid] = held > 0 ? peak : px;
    const signal = ret + a.hype * 0.05;
    if (held > 0 && px < peak * (1 - a.trailingStop) && a.hype < 0.3) {
      submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side: 'SELL', qty: Math.min(held, a.clip * 2), tag: 'AGENT' });
      continue;
    }
    const noise = rand(w.rng);
    if (signal > a.entryThreshold && held < a.maxPosition && noise < 0.6 + a.hype * 0.4) {
      submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side: 'BUY', qty: a.clip * (1 + a.hype), tag: 'AGENT' });
    } else if (signal < -a.entryThreshold && noise < 0.5) {
      if (held > 0) submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side: 'SELL', qty: Math.min(held, a.clip), tag: 'AGENT' });
      else if (a.allowShort && held > -a.maxPosition)
        submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side: 'SELL', qty: a.clip, tag: 'AGENT' });
    }
    const cb = a.callBuying;
    if (cb && a.hype > 0.2 && px > 0) {
      let held = 0;
      for (const op of Object.values(acct.options)) if (w.options[op.seriesId]?.underlyingId === iid) held += op.qty;
      if (held < cb.maxContracts) {
        const strikeStep = px >= 50 ? 10 : px >= 10 ? 5 : 1;
        const strike = Math.max(strikeStep, Math.ceil((px * cb.moneyness) / strikeStep) * strikeStep);
        const expiry = (Math.floor((w.tick + cb.expiryOffsetTicks) / TICKS_PER_DAY) + 1) * TICKS_PER_DAY;
        const sid = seriesId(iid, 'CALL', strike, expiry);
        if (!w.options[sid]) listOptionSeries(w, iid, [strike], [expiry], ['CALL']);
        const n = Math.max(1, Math.round(cb.contractsPerTick * a.hype));
        tradeOption(w, acct.id, sid, 'BUY', Math.min(n, cb.maxContracts - held));
      }
    }
  }
}

// ─────────────── NoiseTrader (everyday flow that ignores price) ───────────────

export function stepNoise(w: WorldState, a: NoiseTraderState): void {
  const acct = getAccount(w, a.accountId);
  if (acct.status === 'LIQUIDATING') return;
  for (const iid of a.instrumentIds) {
    const inst = w.instruments[iid];
    if (!inst || inst.delisted || inst.halted) continue;
    const held = acct.positions[iid]?.qty ?? 0;
    const base = (a.baseline[iid] ??= held);
    if (rand(w.rng) >= a.orderProbability) continue;
    // Even odds at the starting holding, never further than maxDeviation.
    const lean = clamp((held - base) / Math.max(1, a.maxDeviation), -1, 1);
    const side = rand(w.rng) < 0.5 * (1 - lean) ? 'BUY' : 'SELL';
    const qty = a.clip * (0.5 + rand(w.rng));
    submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side, qty, tag: 'AGENT' });
  }
}
