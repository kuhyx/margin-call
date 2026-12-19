// Order book: matching, self-trade prevention, iceberg refill, cancel, L2.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/orderbook.dart';

int _seq = 100;
int nextSeq() => ++_seq;

RestingOrder ro(
  String id,
  String acc,
  String side,
  double price,
  double qty, {
  double? display,
  String tag = '',
}) => RestingOrder(
  id: id,
  accountId: acc,
  instrumentId: 'X',
  side: side,
  type: display == null ? 'LIMIT' : 'ICEBERG',
  price: price,
  qty: qty,
  visibleQty: display == null ? qty : (display < qty ? display : qty),
  displaySize: display ?? qty,
  originalQty: qty,
  filledQty: 0,
  seq: 1,
  tick: 0,
  tag: tag,
);

MatchRequest req(String side, double qty, double? limit, [String acc = 'T']) =>
    MatchRequest(
      side: side,
      qty: qty,
      limitPrice: limit,
      accountId: acc,
      orderId: 'req',
      tag: '',
    );

void main() {
  test('midPrice and best prices need both sides', () {
    final b = createBook('X');
    expect(bestBid(b), isNull);
    expect(bestAsk(b), isNull);
    expect(midPrice(b), isNull);
    insertResting(b, ro('b1', 'A', 'BUY', 9, 5));
    expect(midPrice(b), isNull);
    insertResting(b, ro('a1', 'B', 'SELL', 11, 5));
    expect(midPrice(b), 10);
  });

  test('price-time priority and level merging', () {
    final b = createBook('X');
    insertResting(b, ro('b1', 'A', 'BUY', 9, 1));
    insertResting(b, ro('b2', 'A', 'BUY', 10, 1));
    insertResting(b, ro('b3', 'B', 'BUY', 9, 1));
    expect(b.bids.map((l) => l.price), [10, 9]);
    expect(b.bids[1].orders.map((o) => o.id), ['b1', 'b3']);
    insertResting(b, ro('a1', 'C', 'SELL', 12, 1));
    insertResting(b, ro('a2', 'C', 'SELL', 11, 1));
    expect(b.asks.map((l) => l.price), [11, 12]);
  });

  test('market buy sweeps levels, partial fill leaves rest', () {
    final b = createBook('X');
    insertResting(b, ro('a1', 'S', 'SELL', 10, 3));
    insertResting(b, ro('a2', 'S', 'SELL', 11, 4));
    final r = matchIncoming(b, req('BUY', 5, null), nextSeq);
    expect(r.fills.map((f) => (f.price, f.qty)), [(10.0, 3.0), (11.0, 2.0)]);
    expect(r.remaining, 0);
    expect(b.asks.single.orders.single.qty, 2);
    expect(b.asks.single.orders.single.filledQty, 2);
  });

  test('limit order stops at its price and reports remainder', () {
    final b = createBook('X');
    insertResting(b, ro('a1', 'S', 'SELL', 10, 3));
    insertResting(b, ro('a2', 'S', 'SELL', 11, 4));
    final r = matchIncoming(b, req('BUY', 5, 10), nextSeq);
    expect(r.fills.single.qty, 3);
    expect(r.remaining, 2);
    expect(b.asks.single.price, 11);
    insertResting(b, ro('b1', 'S', 'BUY', 9, 2));
    final s = matchIncoming(b, req('SELL', 5, 9.5), nextSeq);
    expect(s.fills, isEmpty);
    expect(s.remaining, 5);
  });

  test('self-trade prevention cancels the resting order', () {
    final b = createBook('X');
    insertResting(b, ro('own', 'T', 'SELL', 10, 3));
    insertResting(b, ro('oth', 'S', 'SELL', 10, 3));
    final r = matchIncoming(b, req('BUY', 2, null, 'T'), nextSeq);
    expect(r.selfCancelled.map((o) => o.id), ['own']);
    expect(r.fills.single.resting.id, 'oth');
  });

  test('canFill caps the fill and cancels an exhausted counterparty', () {
    final b = createBook('X');
    insertResting(b, ro('a1', 'S1', 'SELL', 10, 5));
    insertResting(b, ro('a2', 'S2', 'SELL', 10, 5));
    final r = matchIncoming(
      b,
      req('BUY', 6, null),
      nextSeq,
      (resting, qty, price) => resting.id == 'a1' ? 0 : 2,
    );
    expect(r.selfCancelled.map((o) => o.id), ['a1']);
    // each fill is capped at 2, so a2 is consumed in three clips
    expect(r.fills.map((f) => f.qty), [2, 2, 1]);
    expect(r.fills.every((f) => f.resting.id == 'a2'), isTrue);
    expect(r.remaining, 1);
    expect(b.asks, isEmpty);
  });

  test('iceberg reveals the next clip and loses time priority', () {
    final b = createBook('X');
    insertResting(b, ro('ice', 'S1', 'SELL', 10, 10, display: 3));
    insertResting(b, ro('plain', 'S2', 'SELL', 10, 4));
    expect(l2Depth(b).asks.single.qty, 7);
    final before = _seq;
    final r = matchIncoming(b, req('BUY', 3, null), nextSeq);
    expect(r.fills.single.qty, 3);
    final orders = b.asks.single.orders;
    expect(orders.map((o) => o.id), ['plain', 'ice']);
    expect(orders[1].visibleQty, 3);
    expect(orders[1].qty, 7);
    expect(orders[1].seq, greaterThan(before));
    // the hidden reserve is not in L2 or liquidity
    expect(l2Depth(b).asks.single.qty, 7);
    expect(sideLiquidity(b, 'SELL'), 7);
  });

  test('find / cancel resting and stop orders', () {
    final b = createBook('X');
    insertResting(b, ro('b1', 'A', 'BUY', 9, 1));
    insertResting(b, ro('b2', 'A', 'BUY', 9, 1));
    insertResting(b, ro('a1', 'B', 'SELL', 11, 1));
    b.stops.add(
      StopOrder(
        id: 'st',
        accountId: 'A',
        instrumentId: 'X',
        side: 'SELL',
        stopPrice: 8,
        qty: 1,
        seq: 1,
        tick: 0,
        tag: '',
      ),
    );
    expect(findResting(b, 'a1')!.price, 11);
    expect(findResting(b, 'nope'), isNull);
    expect(cancelResting(b, 'b1')!.id, 'b1');
    expect(b.bids.single.orders.single.id, 'b2');
    expect(cancelResting(b, 'b2')!.id, 'b2');
    expect(b.bids, isEmpty);
    expect(cancelResting(b, 'a1')!.id, 'a1');
    expect(b.asks, isEmpty);
    expect(cancelResting(b, 'st'), isNull);
    expect(b.stops, isEmpty);
    expect(cancelResting(b, 'st'), isNull);
  });

  test('cancelAllForAccount filters by tag and counts stops', () {
    final b = createBook('X');
    insertResting(b, ro('b1', 'A', 'BUY', 9, 1, tag: 'mm'));
    insertResting(b, ro('b2', 'A', 'BUY', 9, 1));
    insertResting(b, ro('b3', 'B', 'BUY', 8, 1));
    insertResting(b, ro('a1', 'A', 'SELL', 11, 1, tag: 'mm'));
    StopOrder stop(String id, String tag) => StopOrder(
      id: id,
      accountId: 'A',
      instrumentId: 'X',
      side: 'SELL',
      stopPrice: 7,
      qty: 1,
      seq: 1,
      tick: 0,
      tag: tag,
    );
    b.stops
      ..add(stop('s1', 'mm'))
      ..add(stop('s2', ''));
    expect(cancelAllForAccount(b, 'A', 'mm'), 3);
    expect(b.bids.expand((l) => l.orders).map((o) => o.id), ['b2', 'b3']);
    expect(b.asks, isEmpty);
    expect(b.stops.single.id, 's2');
    expect(cancelAllForAccount(b, 'A'), 2);
    expect(b.bids.single.orders.single.id, 'b3');
    clearBook(b);
    expect(b.bids, isEmpty);
    expect(b.asks, isEmpty);
    expect(b.stops, isEmpty);
  });

  test('l2Depth aggregates and limits depth; sweep estimate', () {
    final b = createBook('X');
    for (var i = 0; i < 4; i++) {
      insertResting(b, ro('b$i', 'A', 'BUY', 9.0 - i, 2));
      insertResting(b, ro('a$i', 'B', 'SELL', 11.0 + i, 2));
    }
    insertResting(b, ro('a0b', 'C', 'SELL', 11, 3));
    b.lastPrice = 10.5;
    final d = l2Depth(b, 2);
    expect(d.instrumentId, 'X');
    expect(d.bids.map((l) => l.price), [9, 8]);
    expect(d.asks.map((l) => (l.price, l.qty, l.orders)), [
      (11.0, 5.0, 2),
      (12.0, 2.0, 1),
    ]);
    expect(d.bestBid, 9);
    expect(d.bestAsk, 11);
    expect(d.spread, 2);
    expect(d.last, 10.5);
    final e = l2Depth(createBook('Y'));
    expect(e.spread, isNull);
    expect(e.bids, isEmpty);
    expect(sideLiquidity(b, 'BUY', 2), 4);
    expect(sideLiquidity(b, 'BUY'), 8);
    // buy 6: 5 at 11 plus 1 at 12
    expect(estimateSweepPrice(b, 'BUY', 6), closeTo((55 + 12) / 6, 1e-12));
    expect(estimateSweepPrice(b, 'SELL', 3), closeTo((18 + 8) / 3, 1e-12));
    // more than the book holds averages what is available
    expect(estimateSweepPrice(b, 'SELL', 100), closeTo(60 / 8, 1e-12));
    expect(estimateSweepPrice(createBook('Z'), 'BUY', 1), isNull);
  });
}
