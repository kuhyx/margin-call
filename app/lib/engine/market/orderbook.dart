/// Price-time priority limit order book. Pure data + functions so the book
/// serializes directly into save files.
///
/// Prices may be negative (physically settled futures can trade below zero).
/// Matching never invents prices: every fill happens at a resting order's
/// price.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';

OrderBookState createBook(String instrumentId) {
  return OrderBookState(
    instrumentId: instrumentId,
    bids: [],
    asks: [],
    stops: [],
    lastTradeTick: -1,
    dayVolume: 0,
    totalVolume: 0,
  );
}

const double _eps = 1e-9;

/// Does a bid at `bidPrice` cross an ask at `askPrice`?
bool _crosses(double bidPrice, double askPrice) => bidPrice >= askPrice - _eps;

double? bestBid(OrderBookState book) {
  return book.bids.isEmpty ? null : book.bids[0].price;
}

double? bestAsk(OrderBookState book) {
  return book.asks.isEmpty ? null : book.asks[0].price;
}

double? midPrice(OrderBookState book) {
  final b = bestBid(book);
  final a = bestAsk(book);
  if (b == null || a == null) return null;
  return (a + b) / 2;
}

bool _betterBid(double a, double b) => a > b + _eps;

bool _betterAsk(double a, double b) => a < b - _eps;

/// Insert a resting order at the back of its price level (time priority).
void insertResting(OrderBookState book, RestingOrder order) {
  final levels = order.side == 'BUY' ? book.bids : book.asks;
  // better(a,b): is price a strictly better than b for this side?
  final better = order.side == 'BUY' ? _betterBid : _betterAsk;
  var lo = 0;
  var hi = levels.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    final lvl = levels[mid];
    if (better(lvl.price, order.price)) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final existing = lo < levels.length ? levels[lo] : null;
  if (existing != null && (existing.price - order.price).abs() < _eps) {
    existing.orders.add(order);
  } else {
    levels.insert(lo, PriceLevel(price: order.price, orders: [order]));
  }
}

class MatchRequest {
  MatchRequest({
    required this.side,
    required this.qty,
    required this.limitPrice,
    required this.accountId,
    required this.orderId,
    required this.tag,
  });

  String side;
  double qty;

  /// null => MARKET (sweep any price).
  double? limitPrice;
  String accountId;
  String orderId;
  String tag;
}

class MatchFill {
  MatchFill({required this.price, required this.qty, required this.resting});

  double price;
  double qty;
  RestingOrder resting;
}

/// Return value of [matchIncoming] (an inline object type in TS).
class MatchResult {
  MatchResult({
    required this.fills,
    required this.remaining,
    required this.selfCancelled,
  });

  List<MatchFill> fills;
  double remaining;
  List<RestingOrder> selfCancelled;
}

/// Consume liquidity from the opposite side. Mutates the book; returns fills
/// in execution order. Self-trade prevention: resting orders from the same
/// account are cancelled ("cancel resting") instead of matched.
MatchResult matchIncoming(
  OrderBookState book,
  MatchRequest req,
  int Function() nextSeq, [
  double Function(RestingOrder resting, double qty, double price)? canFill,
]) {
  final levels = req.side == 'BUY' ? book.asks : book.bids;
  final fills = <MatchFill>[];
  final selfCancelled = <RestingOrder>[];
  var remaining = req.qty;

  while (remaining > _eps && levels.isNotEmpty) {
    final level = levels[0];
    final limitPrice = req.limitPrice;
    if (limitPrice != null) {
      final ok = req.side == 'BUY'
          ? _crosses(limitPrice, level.price)
          : _crosses(level.price, limitPrice);
      if (!ok) break;
    }
    while (remaining > _eps && level.orders.isNotEmpty) {
      final resting = level.orders[0];
      if (resting.accountId == req.accountId) {
        level.orders.removeAt(0);
        selfCancelled.add(resting);
        continue;
      }
      var qty = math.min(remaining, resting.visibleQty);
      if (canFill != null) {
        qty = math.min(qty, canFill(resting, qty, level.price));
      }
      if (qty <= _eps) {
        // counterparty can no longer honour its quote (e.g. reserves
        // exhausted)
        level.orders.removeAt(0);
        selfCancelled.add(resting);
        continue;
      }
      fills.add(MatchFill(price: level.price, qty: qty, resting: resting));
      remaining -= qty;
      resting
        ..qty -= qty
        ..visibleQty -= qty
        ..filledQty += qty;
      if (resting.qty <= _eps) {
        level.orders.removeAt(0);
      } else if (resting.visibleQty <= _eps) {
        // Iceberg refill: reveal next clip and lose time priority.
        level.orders.removeAt(0);
        resting.visibleQty = math.min(resting.displaySize, resting.qty);
        resting.seq = nextSeq();
        level.orders.add(resting);
      }
    }
    if (level.orders.isEmpty) levels.removeAt(0);
  }
  return MatchResult(
    fills: fills,
    remaining: math.max<double>(0, remaining),
    selfCancelled: selfCancelled,
  );
}

RestingOrder? findResting(OrderBookState book, String orderId) {
  for (final levels in [book.bids, book.asks]) {
    for (final lvl in levels) {
      for (final x in lvl.orders) {
        if (x.id == orderId) return x;
      }
    }
  }
  return null;
}

RestingOrder? cancelResting(OrderBookState book, String orderId) {
  for (final levels in [book.bids, book.asks]) {
    for (var i = 0; i < levels.length; i++) {
      final lvl = levels[i];
      final idx = lvl.orders.indexWhere((x) => x.id == orderId);
      if (idx >= 0) {
        final o = lvl.orders.removeAt(idx);
        if (lvl.orders.isEmpty) levels.removeAt(i);
        return o;
      }
    }
  }
  final sIdx = book.stops.indexWhere((s) => s.id == orderId);
  if (sIdx >= 0) {
    book.stops.removeAt(sIdx);
  }
  return null;
}

/// Remove every resting & stop order belonging to an account. Returns count
/// removed.
int cancelAllForAccount(OrderBookState book, String accountId, [String? tag]) {
  var n = 0;
  for (final levels in [book.bids, book.asks]) {
    for (var i = levels.length - 1; i >= 0; i--) {
      final lvl = levels[i];
      final before = lvl.orders.length;
      lvl.orders = lvl.orders
          .where(
            (o) => !(o.accountId == accountId && (tag == null || o.tag == tag)),
          )
          .toList();
      n += before - lvl.orders.length;
      if (lvl.orders.isEmpty) levels.removeAt(i);
    }
  }
  final sb = book.stops.length;
  book.stops = book.stops
      .where(
        (s) => !(s.accountId == accountId && (tag == null || s.tag == tag)),
      )
      .toList();
  return n + (sb - book.stops.length);
}

/// Cancels [acct]'s resting orders and stops in [book] except those that
/// only shrink its position there.
void cancelAddingOrders(OrderBookState book, Account acct) {
  final pos = acct.positions[book.instrumentId]?.qty ?? 0.0;
  bool keep(String accountId, String side) =>
      accountId != acct.id || (side == 'BUY' ? pos < 0 : pos > 0);
  for (final levels in [book.bids, book.asks]) {
    for (var i = levels.length - 1; i >= 0; i--) {
      final lvl = levels[i];
      lvl.orders = lvl.orders.where((o) => keep(o.accountId, o.side)).toList();
      if (lvl.orders.isEmpty) levels.removeAt(i);
    }
  }
  book.stops = book.stops.where((o) => keep(o.accountId, o.side)).toList();
}

void clearBook(OrderBookState book) {
  book
    ..bids = []
    ..asks = []
    ..stops = [];
}

class DepthLevel {
  DepthLevel({required this.price, required this.qty, required this.orders});

  double price;
  double qty;
  int orders;
}

class L2Depth {
  L2Depth({
    required this.instrumentId,
    required this.bids,
    required this.asks,
    required this.bestBid,
    required this.bestAsk,
    required this.spread,
    required this.last,
  });

  String instrumentId;
  List<DepthLevel> bids;
  List<DepthLevel> asks;
  double? bestBid;
  double? bestAsk;
  double? spread;
  double? last;
}

/// Aggregated level-2 view (visible quantity only — iceberg reserves stay
/// hidden).
L2Depth l2Depth(OrderBookState book, [int depth = 10]) {
  List<DepthLevel> agg(List<PriceLevel> levels) => levels
      .take(depth)
      .map(
        (l) => DepthLevel(
          price: l.price,
          qty: l.orders.fold<double>(0, (s, o) => s + o.visibleQty),
          orders: l.orders.length,
        ),
      )
      .toList();
  final b = bestBid(book);
  final a = bestAsk(book);
  return L2Depth(
    instrumentId: book.instrumentId,
    bids: agg(book.bids),
    asks: agg(book.asks),
    bestBid: b,
    bestAsk: a,
    spread: a != null && b != null ? a - b : null,
    last: book.lastPrice,
  );
}

/// Total visible quantity on one side within `levels` levels (liquidity
/// estimate).
double sideLiquidity(OrderBookState book, String side, [int maxLevels = 50]) {
  final levels = side == 'BUY' ? book.bids : book.asks;
  var q = 0.0;
  for (var i = 0; i < math.min(levels.length, maxLevels); i++) {
    for (final o in levels[i].orders) {
      q += o.visibleQty;
    }
  }
  return q;
}

/// Estimated average execution price for a market order of `qty` (null if
/// book empty).
double? estimateSweepPrice(OrderBookState book, String side, double qty) {
  final levels = side == 'BUY' ? book.asks : book.bids;
  var rem = qty;
  var cost = 0.0;
  var filled = 0.0;
  for (final lvl in levels) {
    for (final o in lvl.orders) {
      final q = math.min(rem, o.visibleQty);
      cost += q * lvl.price;
      filled += q;
      rem -= q;
      if (rem <= _eps) return cost / filled;
    }
  }
  return filled > 0 ? cost / filled : null;
}
