/**
 * Exchange: order entry, risk checks, matching, settlement, stop triggers and
 * market-data (tape, candles). All prices are discovered here.
 */
import { quantize } from '../core/math';
import type {
  Account,
  Fill,
  Id,
  Instrument,
  OrderBookState,
  OrderTag,
  RestingOrder,
  Side,
  StopOrder,
  WorldState,
} from '../core/types';
import { EngineError, getAccount, getInstrument, nextSeq } from '../core/world';
import { maxAllowedQty } from './risk';
import { recordCandle } from './tape';
import {
  bestAsk,
  bestBid,
  cancelResting,
  estimateSweepPrice,
  findResting,
  insertResting,
  matchIncoming,
} from './orderbook';
import { markPrice } from './pricing';

export { maxAllowedQty, shortableSupply } from './risk';
export { recordCandle, resetDailyStats } from './tape';

export type OrderRequest =
  | { type: 'LIMIT'; accountId: Id; instrumentId: Id; side: Side; qty: number; price: number; tag?: OrderTag; postOnly?: boolean }
  | { type: 'MARKET'; accountId: Id; instrumentId: Id; side: Side; qty: number; tag?: OrderTag }
  | { type: 'STOP_LOSS'; accountId: Id; instrumentId: Id; side: Side; qty: number; stopPrice: number; limitPrice?: number | null; tag?: OrderTag }
  | { type: 'ICEBERG'; accountId: Id; instrumentId: Id; side: Side; qty: number; price: number; displaySize: number; tag?: OrderTag }
  | { type: 'CANCEL'; accountId: Id; instrumentId: Id; orderId: Id };

export type OrderStatus = 'FILLED' | 'PARTIAL' | 'RESTING' | 'CANCELLED' | 'REJECTED' | 'STOP_PENDING';

export interface OrderResult {
  orderId: Id;
  status: OrderStatus;
  filledQty: number;
  avgPrice: number | null;
  remainingQty: number;
  reason?: string;
  fills: Fill[];
}

const EPS = 1e-9;

/** Optional per-tick listeners (wired by the engine; not persisted). */
export interface ExchangeHooks {
  onFill?: (w: WorldState, fill: Fill) => void;
  canFill?: (w: WorldState, resting: RestingOrder, qty: number, price: number) => number;
}
let hooks: ExchangeHooks = {};
export function setExchangeHooks(h: ExchangeHooks): void {
  hooks = h;
}

function reject(orderId: Id, reason: string): OrderResult {
  return { orderId, status: 'REJECTED', filledQty: 0, avgPrice: null, remainingQty: 0, reason, fills: [] };
}


function canTrade(inst: Instrument): string | null {
  if (!inst.listed) return 'Instrument is not exchange listed';
  if (inst.halted) return 'Trading halted';
  if (inst.delisted) return 'Instrument delisted';
  if (inst.kind === 'FUTURE' && inst.settled) return 'Contract expired';
  return null;
}

export function submitOrder(w: WorldState, req: OrderRequest): OrderResult {
  if (req.type === 'CANCEL') return cancelOrder(w, req.instrumentId, req.orderId, req.accountId);
  const inst = getInstrument(w, req.instrumentId);
  const acct = getAccount(w, req.accountId);
  const book = w.books[inst.id];
  const orderId = `O${nextSeq(w)}`;
  const tag: OrderTag = req.tag ?? 'PLAYER';
  if (!book) return reject(orderId, 'No order book');
  const bad = canTrade(inst);
  if (bad && tag !== 'EXPIRY') return reject(orderId, bad);
  if (!(req.qty > 0) || !Number.isFinite(req.qty)) return reject(orderId, 'Quantity must be positive');

  if (req.type === 'STOP_LOSS') {
    const stop: StopOrder = {
      id: orderId,
      accountId: acct.id,
      instrumentId: inst.id,
      side: req.side,
      stopPrice: quantize(req.stopPrice, inst.tickSize),
      qty: req.qty,
      limitPrice: req.limitPrice == null ? null : quantize(req.limitPrice, inst.tickSize),
      seq: nextSeq(w),
      tick: w.tick,
      tag,
    };
    book.stops.push(stop);
    return { orderId, status: 'STOP_PENDING', filledQty: 0, avgPrice: null, remainingQty: req.qty, fills: [] };
  }

  const limitPrice = req.type === 'MARKET' ? null : quantize(req.price, inst.tickSize);
  const est =
    limitPrice ??
    estimateSweepPrice(book, req.side, req.qty) ??
    (req.side === 'BUY' ? bestAsk(book) : bestBid(book)) ??
    markPrice(w, inst.id);
  const allowed = maxAllowedQty(w, acct, inst, req.side, req.qty, est, tag);
  if (allowed <= EPS) return reject(orderId, acct.margin.enabled ? 'Insufficient buying power / borrow' : 'Insufficient funds or inventory');
  const qty = Math.min(req.qty, allowed);

  if (req.type === 'LIMIT' && req.postOnly) {
    const opp = req.side === 'BUY' ? bestAsk(book) : bestBid(book);
    if (opp !== null && limitPrice !== null && (req.side === 'BUY' ? limitPrice >= opp : limitPrice <= opp))
      return reject(orderId, 'Post-only order would cross');
  }

  const result = executeAgainstBook(w, book, inst, acct, orderId, req.side, qty, limitPrice, tag);

  if (req.type !== 'MARKET' && result.remainingQty > EPS && limitPrice !== null) {
    const display = req.type === 'ICEBERG' ? Math.max(inst.tickSize, Math.min(req.displaySize, result.remainingQty)) : result.remainingQty;
    const resting: RestingOrder = {
      id: orderId,
      accountId: acct.id,
      instrumentId: inst.id,
      side: req.side,
      type: req.type === 'ICEBERG' ? 'ICEBERG' : 'LIMIT',
      price: limitPrice,
      qty: result.remainingQty,
      visibleQty: display,
      displaySize: req.type === 'ICEBERG' ? req.displaySize : result.remainingQty,
      originalQty: qty,
      filledQty: result.filledQty,
      seq: nextSeq(w),
      tick: w.tick,
      tag,
    };
    insertResting(book, resting);
    result.status = result.filledQty > EPS ? 'PARTIAL' : 'RESTING';
  } else if (req.type === 'MARKET' && result.remainingQty > EPS) {
    result.status = result.filledQty > EPS ? 'PARTIAL' : 'CANCELLED';
    result.reason = 'Insufficient liquidity (IOC remainder cancelled)';
  }
  if (qty < req.qty - EPS) result.reason = `Reduced to ${qty.toFixed(2)} by risk limits`;
  processStops(w, inst.id);
  return result;
}

function executeAgainstBook(
  w: WorldState,
  book: OrderBookState,
  inst: Instrument,
  acct: Account,
  orderId: Id,
  side: Side,
  qty: number,
  limitPrice: number | null,
  tag: OrderTag,
): OrderResult {
  const { fills: raw, remaining } = matchIncoming(
    book,
    { side, qty, limitPrice, accountId: acct.id, orderId, tag },
    () => nextSeq(w),
    hooks.canFill ? (r, q, p) => hooks.canFill!(w, r, q, p) : undefined,
  );
  const fills: Fill[] = [];
  let notional = 0;
  let filled = 0;
  for (const mf of raw) {
    const fill: Fill = {
      seq: nextSeq(w),
      tick: w.tick,
      instrumentId: inst.id,
      price: mf.price,
      qty: mf.qty,
      buyAccountId: side === 'BUY' ? acct.id : mf.resting.accountId,
      sellAccountId: side === 'SELL' ? acct.id : mf.resting.accountId,
      buyOrderId: side === 'BUY' ? orderId : mf.resting.id,
      sellOrderId: side === 'SELL' ? orderId : mf.resting.id,
      aggressor: side,
      buyTag: side === 'BUY' ? tag : mf.resting.tag,
      sellTag: side === 'SELL' ? tag : mf.resting.tag,
    };
    settleFill(w, inst, fill);
    fills.push(fill);
    notional += mf.price * mf.qty;
    filled += mf.qty;
  }
  return {
    orderId,
    status: remaining <= EPS ? 'FILLED' : 'PARTIAL',
    filledQty: filled,
    avgPrice: filled > 0 ? notional / filled : null,
    remainingQty: remaining,
    fills,
  };
}

/** Move cash & units, maintain avg cost / realized P&L / short interest, record market data. */
export function settleFill(w: WorldState, inst: Instrument, f: Fill): void {
  const buyer = getAccount(w, f.buyAccountId);
  const seller = getAccount(w, f.sellAccountId);
  const cash = f.price * f.qty * inst.multiplier;
  buyer.cash -= cash;
  seller.cash += cash;
  const siBefore = shortOf(buyer, inst.id) + shortOf(seller, inst.id);
  applyPositionChange(w, buyer, inst, f.qty, f.price);
  applyPositionChange(w, seller, inst, -f.qty, f.price);
  const siAfter = shortOf(buyer, inst.id) + shortOf(seller, inst.id);
  inst.shortInterest = Math.max(0, inst.shortInterest + siAfter - siBefore);

  const book = w.books[inst.id];
  if (book) {
    book.lastPrice = f.price;
    book.lastTradeTick = w.tick;
    book.dayOpen ??= f.price;
    book.dayHigh = Math.max(book.dayHigh ?? f.price, f.price);
    book.dayLow = Math.min(book.dayLow ?? f.price, f.price);
    book.dayVolume += f.qty;
    book.totalVolume += f.qty;
  }
  if (f.price < 0) w.counters.negativePriceTrades += 1;
  recordCandle(w, inst.id, f.price, f.qty);
  w.recentFills.push(f);
  if (w.recentFills.length > w.config.maxRecentFills) w.recentFills.splice(0, w.recentFills.length - w.config.maxRecentFills);
  hooks.onFill?.(w, f);
}

const shortOf = (a: Account, iid: Id): number => Math.max(0, -(a.positions[iid]?.qty ?? 0));

/** Signed position update with average-cost accounting. Returns realized P&L. */
export function applyPositionChange(w: WorldState, acct: Account, inst: Instrument, dq: number, price: number): number {
  const p = (acct.positions[inst.id] ??= { qty: 0, avgCost: price, realizedPnl: 0 });
  let realized = 0;
  if (p.qty === 0 || Math.sign(p.qty) === Math.sign(dq)) {
    const newQty = p.qty + dq;
    p.avgCost = (p.avgCost * Math.abs(p.qty) + price * Math.abs(dq)) / Math.abs(newQty);
    p.qty = newQty;
  } else {
    const closing = Math.min(Math.abs(dq), Math.abs(p.qty));
    realized = closing * (price - p.avgCost) * Math.sign(p.qty) * inst.multiplier;
    p.qty += dq;
    if (Math.abs(p.qty) < EPS) p.qty = 0;
    if (Math.abs(dq) > closing + EPS) p.avgCost = price; // flipped through zero
  }
  p.realizedPnl += realized;
  acct.stats.realizedGainsYtd += realized;
  recordRealizedForCompany(w, acct, inst, realized);
  if (p.qty === 0 && Math.abs(p.realizedPnl) < EPS) delete acct.positions[inst.id];
  return realized;
}

function recordRealizedForCompany(w: WorldState, acct: Account, inst: Instrument, realized: number): void {
  if (realized === 0) return;
  const ent = w.entities[acct.ownerId];
  const company = ent?.companyId ? w.companies[ent.companyId] : undefined;
  if (!company) return;
  // Participation exemption: gains on >=10% equity stakes are exempt in a HOLDING_HAVEN.
  if (inst.kind === 'EQUITY' && company.jurisdiction === 'HOLDING_HAVEN') {
    const held = Math.abs(acct.positions[inst.id]?.qty ?? 0);
    if ((held + 0) / Math.max(1, inst.sharesOutstanding) >= 0.1 || realized > 0) {
      company.accruals.exemptGains += realized;
      return;
    }
  }
  company.accruals.realizedGains += realized;
}

export function cancelOrder(w: WorldState, instrumentId: Id, orderId: Id, accountId: Id): OrderResult {
  const book = w.books[instrumentId];
  if (!book) return reject(orderId, 'No order book');
  const resting = findResting(book, orderId);
  const stop = book.stops.find((s) => s.id === orderId);
  if ((resting && resting.accountId !== accountId) || (stop && stop.accountId !== accountId))
    return reject(orderId, 'Order belongs to another account');
  if (!resting && !stop) return reject(orderId, 'Order not found');
  cancelResting(book, orderId);
  return { orderId, status: 'CANCELLED', filledQty: 0, avgPrice: null, remainingQty: resting?.qty ?? stop?.qty ?? 0, fills: [] };
}

/** Trigger stop orders whose stop price has been crossed by the last trade. */
export function processStops(w: WorldState, instrumentId: Id): void {
  const book = w.books[instrumentId];
  if (!book || book.stops.length === 0) return;
  for (let guard = 0; guard < 50; guard++) {
    const last = book.lastPrice;
    if (last === null) return;
    const idx = book.stops.findIndex((s) => (s.side === 'SELL' ? last <= s.stopPrice + EPS : last >= s.stopPrice - EPS));
    if (idx < 0) return;
    const [stop] = book.stops.splice(idx, 1) as [StopOrder];
    if (!w.accounts[stop.accountId]) continue;
    const inst = getInstrument(w, instrumentId);
    const acct = getAccount(w, stop.accountId);
    const held = acct.positions[instrumentId]?.qty ?? 0;
    // Stop-losses only reduce: never open a new position from a triggered stop.
    const qty = stop.side === 'SELL' ? Math.min(stop.qty, Math.max(0, held)) : Math.min(stop.qty, Math.max(0, -held));
    if (qty <= EPS) continue;
    const orderId = stop.id;
    const res = executeAgainstBook(w, book, inst, acct, orderId, stop.side, qty, stop.limitPrice, stop.tag);
    if (stop.limitPrice !== null && res.remainingQty > EPS) {
      insertResting(book, {
        id: orderId,
        accountId: acct.id,
        instrumentId,
        side: stop.side,
        type: 'LIMIT',
        price: stop.limitPrice,
        qty: res.remainingQty,
        visibleQty: res.remainingQty,
        displaySize: res.remainingQty,
        originalQty: qty,
        filledQty: res.filledQty,
        seq: nextSeq(w),
        tick: w.tick,
        tag: stop.tag,
      });
    }
  }
}


/** Off-book transfer at an agreed price (tender offers, ETF creation, deliveries). */
export function transferUnits(w: WorldState, instrumentId: Id, fromId: Id, toId: Id, qty: number, price: number): void {
  if (qty <= 0) return;
  const inst = getInstrument(w, instrumentId);
  const from = getAccount(w, fromId);
  const to = getAccount(w, toId);
  const cash = price * qty * inst.multiplier;
  to.cash -= cash;
  from.cash += cash;
  const siBefore = shortOf(from, instrumentId) + shortOf(to, instrumentId);
  applyPositionChange(w, to, inst, qty, price);
  applyPositionChange(w, from, inst, -qty, price);
  inst.shortInterest = Math.max(0, inst.shortInterest + shortOf(from, instrumentId) + shortOf(to, instrumentId) - siBefore);
}

export function assertListed(inst: Instrument): void {
  const bad = canTrade(inst);
  if (bad) throw new EngineError('NOT_TRADABLE', bad);
}

