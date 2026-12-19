/// Market data: hourly candles and daily OHLC/volume stats.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';

void recordCandle(WorldState w, String instrumentId, double price, double qty) {
  final list = w.candles[instrumentId] ??= [];
  final last = list.isEmpty ? null : list[list.length - 1];
  if (last != null && last.tick == w.tick) {
    last
      ..high = math.max(last.high, price)
      ..low = math.min(last.low, price)
      ..close = price
      ..volume += qty;
  } else {
    list.add(
      Candle(
        tick: w.tick,
        open: price,
        high: price,
        low: price,
        close: price,
        volume: qty,
      ),
    );
    if (list.length > w.config.maxCandles) {
      list.removeRange(0, list.length - w.config.maxCandles);
    }
  }
}

void resetDailyStats(WorldState w) {
  for (final b in w.books.values) {
    b
      ..dayOpen = null
      ..dayHigh = null
      ..dayLow = null
      ..dayVolume = 0;
  }
}
