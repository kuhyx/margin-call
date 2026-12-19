/** Market data: hourly candles and daily OHLC/volume stats. */
import type { Id, WorldState } from '../core/types';

export function recordCandle(w: WorldState, instrumentId: Id, price: number, qty: number): void {
  const list = (w.candles[instrumentId] ??= []);
  const last = list[list.length - 1];
  if (last && last.tick === w.tick) {
    last.high = Math.max(last.high, price);
    last.low = Math.min(last.low, price);
    last.close = price;
    last.volume += qty;
  } else {
    list.push({ tick: w.tick, open: price, high: price, low: price, close: price, volume: qty });
    if (list.length > w.config.maxCandles) list.splice(0, list.length - w.config.maxCandles);
  }
}

export function resetDailyStats(w: WorldState): void {
  for (const b of Object.values(w.books)) {
    b.dayOpen = null;
    b.dayHigh = null;
    b.dayLow = null;
    b.dayVolume = 0;
  }
}
