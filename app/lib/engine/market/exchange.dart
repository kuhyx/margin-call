/// Exchange: order entry, risk checks, matching, settlement, stop triggers and
/// market-data (tape, candles). All prices are discovered here.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/exchange_part2.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/market/risk.dart';

export 'package:margin_call/engine/market/exchange_part2.dart';
export 'package:margin_call/engine/market/risk.dart'
    show maxAllowedQty, shortableSupply;
export 'package:margin_call/engine/market/tape.dart'
    show recordCandle, resetDailyStats;

const double _eps = 1e-9;

OrderResult _reject(String orderId, String reason) => OrderResult(
  orderId: orderId,
  status: 'REJECTED',
  filledQty: 0,
  avgPrice: null,
  remainingQty: 0,
  reason: reason,
  fills: [],
);

String? _canTrade(Instrument inst) {
  if (!inst.listed) return 'Instrument is not exchange listed';
  if (inst.halted) return 'Trading halted';
  if (inst.delisted) return 'Instrument delisted';
  if (inst is FutureInstrument && inst.settled) return 'Contract expired';
  return null;
}

OrderResult submitOrder(WorldState w, OrderRequest req) {
  final String side;
  final double reqQty;
  final String? reqTag;
  switch (req) {
    case CancelOrderRequest():
      return cancelOrder(w, req.instrumentId, req.orderId, req.accountId);
    case LimitOrderRequest():
      side = req.side;
      reqQty = req.qty;
      reqTag = req.tag;
    case MarketOrderRequest():
      side = req.side;
      reqQty = req.qty;
      reqTag = req.tag;
    case StopLossOrderRequest():
      side = req.side;
      reqQty = req.qty;
      reqTag = req.tag;
    case IcebergOrderRequest():
      side = req.side;
      reqQty = req.qty;
      reqTag = req.tag;
  }
  final inst = getInstrument(w, req.instrumentId);
  final acct = getAccount(w, req.accountId);
  final book = w.books[inst.id];
  final orderId = 'O${nextSeq(w)}';
  final tag = reqTag ?? 'PLAYER';
  if (book == null) return _reject(orderId, 'No order book');
  final bad = _canTrade(inst);
  if (bad != null && tag != 'EXPIRY') return _reject(orderId, bad);
  if (!(reqQty > 0) || !reqQty.isFinite) {
    return _reject(orderId, 'Quantity must be positive');
  }

  if (req is StopLossOrderRequest) {
    final stopLimit = req.limitPrice;
    final stop = StopOrder(
      id: orderId,
      accountId: acct.id,
      instrumentId: inst.id,
      side: side,
      stopPrice: quantize(req.stopPrice, inst.tickSize),
      qty: reqQty,
      limitPrice: stopLimit == null ? null : quantize(stopLimit, inst.tickSize),
      seq: nextSeq(w),
      tick: w.tick,
      tag: tag,
    );
    book.stops.add(stop);
    return OrderResult(
      orderId: orderId,
      status: 'STOP_PENDING',
      filledQty: 0,
      avgPrice: null,
      remainingQty: reqQty,
      fills: [],
    );
  }

  final limitPrice = switch (req) {
    LimitOrderRequest() => quantize(req.price, inst.tickSize),
    IcebergOrderRequest() => quantize(req.price, inst.tickSize),
    _ => null,
  };
  final est =
      limitPrice ??
      estimateSweepPrice(book, side, reqQty) ??
      (side == 'BUY' ? bestAsk(book) : bestBid(book)) ??
      markPrice(w, inst.id);
  final allowed = maxAllowedQty(w, acct, inst, side, reqQty, est, tag);
  if (allowed <= _eps) {
    return _reject(
      orderId,
      acct.margin.enabled
          ? 'Insufficient buying power / borrow'
          : 'Insufficient funds or inventory',
    );
  }
  final qty = math.min(reqQty, allowed);

  if (req is LimitOrderRequest && req.postOnly == true) {
    final opp = side == 'BUY' ? bestAsk(book) : bestBid(book);
    if (opp != null &&
        limitPrice != null &&
        (side == 'BUY' ? limitPrice >= opp : limitPrice <= opp)) {
      return _reject(orderId, 'Post-only order would cross');
    }
  }

  final result = _executeAgainstBook(
    w,
    book,
    inst,
    acct,
    orderId,
    side,
    qty,
    limitPrice,
    tag,
  );

  if (req is! MarketOrderRequest &&
      result.remainingQty > _eps &&
      limitPrice != null) {
    final display = req is IcebergOrderRequest
        ? math.max(
            inst.tickSize,
            math.min(req.displaySize, result.remainingQty),
          )
        : result.remainingQty;
    final resting = RestingOrder(
      id: orderId,
      accountId: acct.id,
      instrumentId: inst.id,
      side: side,
      type: req is IcebergOrderRequest ? 'ICEBERG' : 'LIMIT',
      price: limitPrice,
      qty: result.remainingQty,
      visibleQty: display,
      displaySize: req is IcebergOrderRequest
          ? req.displaySize
          : result.remainingQty,
      originalQty: qty,
      filledQty: result.filledQty,
      seq: nextSeq(w),
      tick: w.tick,
      tag: tag,
    );
    insertResting(book, resting);
    result.status = result.filledQty > _eps ? 'PARTIAL' : 'RESTING';
  } else if (req is MarketOrderRequest && result.remainingQty > _eps) {
    result.status = result.filledQty > _eps ? 'PARTIAL' : 'CANCELLED';
    result.reason = 'Insufficient liquidity (IOC remainder cancelled)';
  }
  if (qty < reqQty - _eps) {
    result.reason = 'Reduced to ${jsFixed(qty, 2)} by risk limits';
  }
  processStops(w, inst.id);
  return result;
}

OrderResult _executeAgainstBook(
  WorldState w,
  OrderBookState book,
  Instrument inst,
  Account acct,
  String orderId,
  String side,
  double qty,
  double? limitPrice,
  String tag,
) {
  final canFill = exchangeHooks.canFill;
  final match = matchIncoming(
    book,
    MatchRequest(
      side: side,
      qty: qty,
      limitPrice: limitPrice,
      accountId: acct.id,
      orderId: orderId,
      tag: tag,
    ),
    () => nextSeq(w),
    canFill != null ? (r, q, p) => canFill(w, r, q, p) : null,
  );
  final raw = match.fills;
  final remaining = match.remaining;
  final fills = <Fill>[];
  double notional = 0;
  double filled = 0;
  for (final mf in raw) {
    final fill = Fill(
      seq: nextSeq(w),
      tick: w.tick,
      instrumentId: inst.id,
      price: mf.price,
      qty: mf.qty,
      buyAccountId: side == 'BUY' ? acct.id : mf.resting.accountId,
      sellAccountId: side == 'SELL' ? acct.id : mf.resting.accountId,
      buyOrderId: side == 'BUY' ? orderId : mf.resting.id,
      sellOrderId: side == 'SELL' ? orderId : mf.resting.id,
      aggressor: side,
      buyTag: side == 'BUY' ? tag : mf.resting.tag,
      sellTag: side == 'SELL' ? tag : mf.resting.tag,
    );
    settleFill(w, inst, fill);
    fills.add(fill);
    notional += mf.price * mf.qty;
    filled += mf.qty;
  }
  return OrderResult(
    orderId: orderId,
    status: remaining <= _eps ? 'FILLED' : 'PARTIAL',
    filledQty: filled,
    avgPrice: filled > 0 ? notional / filled : null,
    remainingQty: remaining,
    fills: fills,
  );
}

OrderResult cancelOrder(
  WorldState w,
  String instrumentId,
  String orderId,
  String accountId,
) {
  final book = w.books[instrumentId];
  if (book == null) return _reject(orderId, 'No order book');
  final resting = findResting(book, orderId);
  StopOrder? stop;
  for (final s in book.stops) {
    if (s.id == orderId) {
      stop = s;
      break;
    }
  }
  if ((resting != null && resting.accountId != accountId) ||
      (stop != null && stop.accountId != accountId)) {
    return _reject(orderId, 'Order belongs to another account');
  }
  if (resting == null && stop == null) {
    return _reject(orderId, 'Order not found');
  }
  cancelResting(book, orderId);
  return OrderResult(
    orderId: orderId,
    status: 'CANCELLED',
    filledQty: 0,
    avgPrice: null,
    remainingQty: resting?.qty ?? stop?.qty ?? 0,
    fills: [],
  );
}

/// Trigger stop orders whose stop price has been crossed by the last trade.
void processStops(WorldState w, String instrumentId) {
  final book = w.books[instrumentId];
  if (book == null || book.stops.isEmpty) return;
  for (var guard = 0; guard < 50; guard++) {
    final last = book.lastPrice;
    if (last == null) return;
    final idx = book.stops.indexWhere(
      (s) => s.side == 'SELL'
          ? last <= s.stopPrice + _eps
          : last >= s.stopPrice - _eps,
    );
    if (idx < 0) return;
    final stop = book.stops.removeAt(idx);
    if (w.accounts[stop.accountId] == null) continue;
    final inst = getInstrument(w, instrumentId);
    final acct = getAccount(w, stop.accountId);
    final held = acct.positions[instrumentId]?.qty ?? 0.0;
    // Stop-losses only reduce: never open a new position from a triggered
    // stop.
    final qty = stop.side == 'SELL'
        ? math.min(stop.qty, math.max<double>(0, held))
        : math.min(stop.qty, math.max<double>(0, -held));
    if (qty <= _eps) continue;
    final orderId = stop.id;
    final res = _executeAgainstBook(
      w,
      book,
      inst,
      acct,
      orderId,
      stop.side,
      qty,
      stop.limitPrice,
      stop.tag,
    );
    final stopLimit = stop.limitPrice;
    if (stopLimit != null && res.remainingQty > _eps) {
      insertResting(
        book,
        RestingOrder(
          id: orderId,
          accountId: acct.id,
          instrumentId: instrumentId,
          side: stop.side,
          type: 'LIMIT',
          price: stopLimit,
          qty: res.remainingQty,
          visibleQty: res.remainingQty,
          displaySize: res.remainingQty,
          originalQty: qty,
          filledQty: res.filledQty,
          seq: nextSeq(w),
          tick: w.tick,
          tag: stop.tag,
        ),
      );
    }
  }
}

void assertListed(Instrument inst) {
  final bad = _canTrade(inst);
  if (bad != null) throw EngineError('NOT_TRADABLE', bad);
}
