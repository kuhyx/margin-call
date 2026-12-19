/**
 * Price-time priority limit order book. Pure data + functions so the book
 * serializes directly into save files.
 *
 * Prices may be negative (physically settled futures can trade below zero).
 * Matching never invents prices: every fill happens at a resting order's price.
 */
import type { Account, Id, OrderBookState, OrderTag, PriceLevel, RestingOrder, Side } from '../core/types';

export function createBook(instrumentId: Id): OrderBookState {
  return {
    instrumentId,
    bids: [],
    asks: [],
    stops: [],
    lastPrice: null,
    lastTradeTick: -1,
    dayOpen: null,
    dayHigh: null,
    dayLow: null,
    dayVolume: 0,
    totalVolume: 0,
  };
}

const EPS = 1e-9;

/** Does a bid at `bidPrice` cross an ask at `askPrice`? */
const crosses = (bidPrice: number, askPrice: number): boolean => bidPrice >= askPrice - EPS;

export function bestBid(book: OrderBookState): number | null {
  return book.bids[0]?.price ?? null;
}

export function bestAsk(book: OrderBookState): number | null {
  return book.asks[0]?.price ?? null;
}

export function midPrice(book: OrderBookState): number | null {
  const b = bestBid(book);
  const a = bestAsk(book);
  if (b === null || a === null) return null;
  return (a + b) / 2;
}

/** Insert a resting order at the back of its price level (time priority). */
export function insertResting(book: OrderBookState, order: RestingOrder): void {
  const levels = order.side === 'BUY' ? book.bids : book.asks;
  // better(a,b): is price a strictly better than b for this side?
  const better = order.side === 'BUY' ? (a: number, b: number) => a > b + EPS : (a: number, b: number) => a < b - EPS;
  let lo = 0;
  let hi = levels.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    const lvl = levels[mid] as PriceLevel;
    if (better(lvl.price, order.price)) lo = mid + 1;
    else hi = mid;
  }
  const existing = levels[lo];
  if (existing && Math.abs(existing.price - order.price) < EPS) existing.orders.push(order);
  else levels.splice(lo, 0, { price: order.price, orders: [order] });
}

export interface MatchRequest {
  side: Side;
  qty: number;
  /** null => MARKET (sweep any price). */
  limitPrice: number | null;
  accountId: Id;
  orderId: Id;
  tag: OrderTag;
}

export interface MatchFill {
  price: number;
  qty: number;
  resting: RestingOrder;
}

/**
 * Consume liquidity from the opposite side. Mutates the book; returns fills in
 * execution order. Self-trade prevention: resting orders from the same account
 * are cancelled ("cancel resting") instead of matched.
 */
export function matchIncoming(
  book: OrderBookState,
  req: MatchRequest,
  nextSeq: () => number,
  canFill?: (resting: RestingOrder, qty: number, price: number) => number,
): { fills: MatchFill[]; remaining: number; selfCancelled: RestingOrder[] } {
  const levels = req.side === 'BUY' ? book.asks : book.bids;
  const fills: MatchFill[] = [];
  const selfCancelled: RestingOrder[] = [];
  let remaining = req.qty;

  while (remaining > EPS && levels.length > 0) {
    const level = levels[0] as PriceLevel;
    if (req.limitPrice !== null) {
      const ok = req.side === 'BUY' ? crosses(req.limitPrice, level.price) : crosses(level.price, req.limitPrice);
      if (!ok) break;
    }
    while (remaining > EPS && level.orders.length > 0) {
      const resting = level.orders[0] as RestingOrder;
      if (resting.accountId === req.accountId) {
        level.orders.shift();
        selfCancelled.push(resting);
        continue;
      }
      let qty = Math.min(remaining, resting.visibleQty);
      if (canFill) qty = Math.min(qty, canFill(resting, qty, level.price));
      if (qty <= EPS) {
        // counterparty can no longer honour its quote (e.g. reserves exhausted)
        level.orders.shift();
        selfCancelled.push(resting);
        continue;
      }
      fills.push({ price: level.price, qty, resting });
      remaining -= qty;
      resting.qty -= qty;
      resting.visibleQty -= qty;
      resting.filledQty += qty;
      if (resting.qty <= EPS) {
        level.orders.shift();
      } else if (resting.visibleQty <= EPS) {
        // Iceberg refill: reveal next clip and lose time priority.
        level.orders.shift();
        resting.visibleQty = Math.min(resting.displaySize, resting.qty);
        resting.seq = nextSeq();
        level.orders.push(resting);
      }
    }
    if (level.orders.length === 0) levels.shift();
  }
  return { fills, remaining: Math.max(0, remaining), selfCancelled };
}

export function findResting(book: OrderBookState, orderId: Id): RestingOrder | undefined {
  for (const levels of [book.bids, book.asks]) {
    for (const lvl of levels) {
      const o = lvl.orders.find((x) => x.id === orderId);
      if (o) return o;
    }
  }
  return undefined;
}

export function cancelResting(book: OrderBookState, orderId: Id): RestingOrder | undefined {
  for (const levels of [book.bids, book.asks]) {
    for (let i = 0; i < levels.length; i++) {
      const lvl = levels[i] as PriceLevel;
      const idx = lvl.orders.findIndex((x) => x.id === orderId);
      if (idx >= 0) {
        const [o] = lvl.orders.splice(idx, 1);
        if (lvl.orders.length === 0) levels.splice(i, 1);
        return o;
      }
    }
  }
  const sIdx = book.stops.findIndex((s) => s.id === orderId);
  if (sIdx >= 0) {
    book.stops.splice(sIdx, 1);
  }
  return undefined;
}

/** Remove every resting & stop order belonging to an account. Returns count removed. */
export function cancelAllForAccount(book: OrderBookState, accountId: Id, tag?: OrderTag): number {
  let n = 0;
  for (const levels of [book.bids, book.asks]) {
    for (let i = levels.length - 1; i >= 0; i--) {
      const lvl = levels[i] as PriceLevel;
      const before = lvl.orders.length;
      lvl.orders = lvl.orders.filter((o) => !(o.accountId === accountId && (tag === undefined || o.tag === tag)));
      n += before - lvl.orders.length;
      if (lvl.orders.length === 0) levels.splice(i, 1);
    }
  }
  const sb = book.stops.length;
  book.stops = book.stops.filter((s) => !(s.accountId === accountId && (tag === undefined || s.tag === tag)));
  return n + (sb - book.stops.length);
}

/** Cancels `acct`'s resting orders and stops in `book` except those that only shrink its position there. */
export function cancelAddingOrders(book: OrderBookState, acct: Account): void {
  const pos = acct.positions[book.instrumentId]?.qty ?? 0;
  const keep = (o: { accountId: Id; side: Side }): boolean => o.accountId !== acct.id || (o.side === 'BUY' ? pos < 0 : pos > 0);
  for (const levels of [book.bids, book.asks]) {
    for (let i = levels.length - 1; i >= 0; i--) {
      const lvl = levels[i] as PriceLevel;
      lvl.orders = lvl.orders.filter(keep);
      if (lvl.orders.length === 0) levels.splice(i, 1);
    }
  }
  book.stops = book.stops.filter(keep);
}

export function clearBook(book: OrderBookState): void {
  book.bids = [];
  book.asks = [];
  book.stops = [];
}

export interface DepthLevel {
  price: number;
  qty: number;
  orders: number;
}

export interface L2Depth {
  instrumentId: Id;
  bids: DepthLevel[];
  asks: DepthLevel[];
  bestBid: number | null;
  bestAsk: number | null;
  spread: number | null;
  last: number | null;
}

/** Aggregated level-2 view (visible quantity only — iceberg reserves stay hidden). */
export function l2Depth(book: OrderBookState, depth = 10): L2Depth {
  const agg = (levels: PriceLevel[]): DepthLevel[] =>
    levels.slice(0, depth).map((l) => ({
      price: l.price,
      qty: l.orders.reduce((s, o) => s + o.visibleQty, 0),
      orders: l.orders.length,
    }));
  const b = bestBid(book);
  const a = bestAsk(book);
  return {
    instrumentId: book.instrumentId,
    bids: agg(book.bids),
    asks: agg(book.asks),
    bestBid: b,
    bestAsk: a,
    spread: a !== null && b !== null ? a - b : null,
    last: book.lastPrice,
  };
}

/** Total visible quantity on one side within `levels` levels (liquidity estimate). */
export function sideLiquidity(book: OrderBookState, side: Side, maxLevels = 50): number {
  const levels = side === 'BUY' ? book.bids : book.asks;
  let q = 0;
  for (let i = 0; i < Math.min(levels.length, maxLevels); i++) {
    for (const o of (levels[i] as PriceLevel).orders) q += o.visibleQty;
  }
  return q;
}

/** Estimated average execution price for a market order of `qty` (null if book empty). */
export function estimateSweepPrice(book: OrderBookState, side: Side, qty: number): number | null {
  const levels = side === 'BUY' ? book.asks : book.bids;
  let rem = qty;
  let cost = 0;
  let filled = 0;
  for (const lvl of levels) {
    for (const o of lvl.orders) {
      const q = Math.min(rem, o.visibleQty);
      cost += q * lvl.price;
      filled += q;
      rem -= q;
      if (rem <= EPS) return cost / filled;
    }
  }
  return filled > 0 ? cost / filled : null;
}
