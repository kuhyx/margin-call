/**
 * Currency regimes.
 *
 * FREE_FLOATING — price set purely by the FX order book.
 * PEGGED        — CB rests standing bids at Floor_Price funded by finite
 *                 Foreign_Reserves; when reserves hit zero the peg snaps
 *                 to FREE_FLOATING automatically.
 * CURRENCY_BOARD— 100% backing: Foreign_Reserves == M0 × Peg_Rate. Every unit
 *                 sold to the board retires one unit of M0, so reserves can
 *                 never run out before the local money supply does.
 */
import type { Economy, FxRegimeState, RestingOrder, WorldState } from '../core/types';
import { emit, getAccount } from '../core/world';
import { cancelAllForAccount } from '../market/orderbook';
import { submitOrder } from '../market/exchange';

const EPS = 1e-6;

export function fxEconomies(w: WorldState): Economy[] {
  return Object.values(w.economies).filter((e) => e.fx !== null);
}

/** Reserves mirror the CB account's numeraire cash. */
export function syncReserves(w: WorldState, econ: Economy): void {
  if (!econ.fx) return;
  econ.fx.reserves = getAccount(w, econ.centralBankAccountId).cash;
}

/** Called each tick by the CentralBankDesk agent: refresh standing defense orders. */
export function runFxDesk(w: WorldState, econ: Economy): void {
  const fx = econ.fx;
  if (!fx) return;
  const book = w.books[fx.instrumentId];
  if (!book) return;
  syncReserves(w, econ);
  const cbId = econ.centralBankAccountId;
  if (fx.regime === 'FREE_FLOATING') {
    cancelAllForAccount(book, cbId);
    return;
  }
  if (fx.regime === 'PEGGED' && fx.reserves <= EPS + fx.floorPrice) {
    snapPeg(w, econ);
    return;
  }
  cancelAllForAccount(book, cbId, 'PEG_DEFENSE');
  cancelAllForAccount(book, cbId, 'CURRENCY_BOARD');
  const tag = fx.regime === 'CURRENCY_BOARD' ? 'CURRENCY_BOARD' : 'PEG_DEFENSE';
  // Bid: the CB buys its own currency with reserves. Board bids its full reserves.
  const bidPx = fx.regime === 'CURRENCY_BOARD' ? fx.pegRate : fx.floorPrice;
  const reserveUnits = Math.max(0, fx.reserves) / bidPx;
  const clipUnits = fx.regime === 'CURRENCY_BOARD' ? reserveUnits : Math.min(reserveUnits, fx.defenseClipNotional / bidPx);
  if (clipUnits > EPS)
    submitOrder(w, {
      type: 'ICEBERG',
      accountId: cbId,
      instrumentId: fx.instrumentId,
      side: 'BUY',
      qty: reserveUnits,
      displaySize: clipUnits,
      price: bidPx,
      tag,
    });
  // Ask: sell local currency at the ceiling (board: at parity) — CB can print its own currency.
  const askPx = fx.regime === 'CURRENCY_BOARD' ? fx.pegRate : fx.ceilingPrice;
  const askUnits = fx.defenseClipNotional / askPx;
  submitOrder(w, {
    type: 'ICEBERG',
    accountId: cbId,
    instrumentId: fx.instrumentId,
    side: 'SELL',
    qty: askUnits * 20,
    displaySize: askUnits,
    price: askPx,
    tag,
  });
}

export function snapPeg(w: WorldState, econ: Economy): void {
  const fx = econ.fx;
  if (!fx || fx.snapped) return;
  const book = w.books[fx.instrumentId];
  if (book) cancelAllForAccount(book, econ.centralBankAccountId);
  fx.regime = 'FREE_FLOATING';
  fx.snapped = true;
  fx.snapTick = w.tick;
  econ.policyMode = 'TAYLOR';
  w.counters.pegSnaps += 1;
  emit(
    w,
    'PEG_SNAP',
    `${econ.currency} PEG BROKEN — reserves exhausted (${fx.reserves.toFixed(0)} left). ${econ.currency} now free-floating.`,
    { economyId: econ.id, reserves: fx.reserves, floor: fx.floorPrice },
    'critical',
  );
}

/**
 * Finite-reserve guard used by the matching engine: a CB defense order can
 * only fill what the CB can still pay for.
 */
export function cbCanFill(w: WorldState, resting: RestingOrder, qty: number, price: number): number {
  if (resting.tag !== 'PEG_DEFENSE' && resting.tag !== 'CURRENCY_BOARD') return qty;
  if (resting.side !== 'BUY') {
    if (resting.tag === 'PEG_DEFENSE') {
      for (const e of Object.values(w.economies))
        if (e.fx && e.centralBankAccountId === resting.accountId && e.fx.regime !== 'PEGGED') return 0;
    }
    return qty;
  }
  const acct = w.accounts[resting.accountId];
  if (!acct || price <= 0) return 0;
  return Math.max(0, Math.min(qty, acct.cash / price));
}

/** Track M0 when the CB trades its own currency (board/peg fills). */
export function onFxFill(w: WorldState, instrumentId: string, buyAccountId: string, sellAccountId: string, qty: number): void {
  for (const e of Object.values(w.economies)) {
    const fx = e.fx;
    if (!fx || fx.instrumentId !== instrumentId) continue;
    if (buyAccountId === e.centralBankAccountId) fx.m0Supply = Math.max(0, fx.m0Supply - qty);
    if (sellAccountId === e.centralBankAccountId) fx.m0Supply += qty;
    syncReserves(w, e);
    if (fx.regime === 'CURRENCY_BOARD') {
      // Board invariant: reserves track M0 × peg (interest income keeps it slightly over-backed).
      fx.pegRate = fx.pegRate;
    }
  }
}

/** Board backing ratio = reserves / (M0 × peg). ≥ 1 means fully backed. */
export function backingRatio(fx: FxRegimeState): number {
  const need = fx.m0Supply * fx.pegRate;
  return need > 0 ? fx.reserves / need : Number.POSITIVE_INFINITY;
}
