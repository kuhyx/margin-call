// Exchange order entry: rejections, risk reduction, post-only, iceberg, cancel.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

const eq = 'EQ:ACME';

WorldState world() {
  final w = emptyWorld(
    scenarioId: 't',
    scenarioName: 't',
    startYear: 2000,
    seed: 1,
    durationTicks: 10,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(id: 'US', name: 'US', currency: 'USD', isNumeraire: true),
  );
  addCompany(
    w,
    CompanyOpts(
      id: 'ACME',
      name: 'Acme',
      ticker: 'ACME',
      economyId: 'US',
      shares: 1000000,
      price: 10,
      cash: 1000000,
    ),
  );
  for (final id in ['A', 'B', 'C']) {
    final acc = addEntity(
      w,
      id: id,
      kind: 'AGENT',
      name: id,
      economyId: 'US',
      cash: 1000000,
    );
    giveUnits(w, acc, eq, 10000, 10);
  }
  return w;
}

LimitOrderRequest lim(
  String a,
  String side,
  double qty,
  double price, {
  bool? postOnly,
  String? tag,
}) => LimitOrderRequest(
  accountId: 'ACC:$a',
  instrumentId: eq,
  side: side,
  qty: qty,
  price: price,
  postOnly: postOnly,
  tag: tag,
);

MarketOrderRequest mkt(String a, String side, double qty, {String? tag}) =>
    MarketOrderRequest(
      accountId: 'ACC:$a',
      instrumentId: eq,
      side: side,
      qty: qty,
      tag: tag,
    );

void main() {
  test('request type discriminators', () {
    expect(lim('A', 'BUY', 1, 1).type, 'LIMIT');
    expect(mkt('A', 'BUY', 1).type, 'MARKET');
    expect(
      StopLossOrderRequest(
        accountId: 'a',
        instrumentId: 'i',
        side: 'SELL',
        qty: 1,
        stopPrice: 1,
      ).type,
      'STOP_LOSS',
    );
    expect(
      IcebergOrderRequest(
        accountId: 'a',
        instrumentId: 'i',
        side: 'SELL',
        qty: 1,
        price: 1,
        displaySize: 1,
      ).type,
      'ICEBERG',
    );
    expect(
      CancelOrderRequest(accountId: 'a', instrumentId: 'i', orderId: 'o').type,
      'CANCEL',
    );
  });

  group('rejections', () {
    test('missing book, unlisted, halted, delisted', () {
      final w = world();
      final inst = w.instruments[eq]!;
      w.books.remove(eq);
      expect(submitOrder(w, mkt('A', 'BUY', 1)).reason, 'No order book');
      w.books[eq] = createBook(eq);
      inst.listed = false;
      var r = submitOrder(w, mkt('A', 'BUY', 1));
      expect(r.status, 'REJECTED');
      expect(r.reason, 'Instrument is not exchange listed');
      inst.listed = true;
      inst.halted = true;
      expect(submitOrder(w, mkt('A', 'BUY', 1)).reason, 'Trading halted');
      inst.halted = false;
      inst.delisted = true;
      r = submitOrder(w, lim('A', 'BUY', 1, 10));
      expect(r.reason, 'Instrument delisted');
      expect(() => assertListed(inst), throwsA(isA<EngineError>()));
      inst.delisted = false;
      assertListed(inst);
    });

    test('settled future rejects except for EXPIRY orders', () {
      final w = world();
      final f = addFuture(
        w,
        id: 'FUT:OIL',
        symbol: 'OIL',
        commodityId: 'OIL',
        economyId: 'US',
        expiryTick: 5,
        contractSize: 10,
        price: 50,
      );
      f.settled = true;
      LimitOrderRequest order(String? tag) => LimitOrderRequest(
        accountId: 'ACC:A',
        instrumentId: f.id,
        side: 'BUY',
        qty: 1,
        price: 50,
        tag: tag,
      );
      expect(submitOrder(w, order(null)).reason, 'Contract expired');
      expect(() => assertListed(f), throwsA(isA<EngineError>()));
      expect(submitOrder(w, order('EXPIRY')).status, 'RESTING');
    });

    test('non-positive or non-finite quantity', () {
      final w = world();
      for (final q in [0.0, -1.0, double.nan, double.infinity]) {
        final r = submitOrder(w, lim('A', 'BUY', q, 10));
        expect(r.status, 'REJECTED');
        expect(r.reason, 'Quantity must be positive');
      }
    });

    test('no cash and no inventory', () {
      final w = world();
      w.accounts['ACC:A']!.cash = 0;
      var r = submitOrder(w, lim('A', 'BUY', 5, 10));
      expect(r.reason, 'Insufficient funds or inventory');
      w.accounts['ACC:B']!.positions.clear();
      r = submitOrder(w, lim('B', 'SELL', 5, 10));
      expect(r.status, 'REJECTED');
      w.accounts['ACC:C']!.margin.enabled = true;
      w.accounts['ACC:C']!.cash = 0;
      w.accounts['ACC:C']!.positions.clear();
      r = submitOrder(w, lim('C', 'SELL', 5, 10));
      expect(r.reason, 'Insufficient buying power / borrow');
    });

    test('quantity is reduced to what cash allows', () {
      final w = world();
      w.accounts['ACC:A']!.cash = 55;
      final r = submitOrder(w, lim('A', 'BUY', 100, 10));
      expect(r.status, 'RESTING');
      expect(r.remainingQty, 5.5);
      expect(r.reason, 'Reduced to 5.50 by risk limits');
    });
  });

  group('limit and market orders', () {
    test('post-only rejects when it would cross, rests otherwise', () {
      final w = world();
      submitOrder(w, lim('B', 'SELL', 10, 11));
      var r = submitOrder(w, lim('A', 'BUY', 5, 11, postOnly: true));
      expect(r.reason, 'Post-only order would cross');
      expect(r.status, 'REJECTED');
      r = submitOrder(w, lim('A', 'BUY', 5, 10.5, postOnly: true));
      expect(r.status, 'RESTING');
      submitOrder(w, lim('C', 'BUY', 3, 9));
      r = submitOrder(w, lim('B', 'SELL', 5, 10.5, postOnly: true));
      expect(r.reason, 'Post-only order would cross');
      expect(bestBid(w.books[eq]!), 10.5);
    });

    test('partial fill rests the remainder; avg price and settlement', () {
      final w = world();
      submitOrder(w, lim('B', 'SELL', 10, 10));
      submitOrder(w, lim('B', 'SELL', 10, 10.5));
      final r = submitOrder(w, lim('A', 'BUY', 30, 10.5, tag: 'T1'));
      expect(r.status, 'PARTIAL');
      expect(r.filledQty, 20);
      expect(r.remainingQty, 10);
      expect(r.avgPrice, closeTo(10.25, 1e-12));
      expect(r.fills.map((f) => f.price), [10, 10.5]);
      expect(r.fills.first.buyTag, 'T1');
      expect(r.fills.first.sellTag, 'PLAYER');
      final book = w.books[eq]!;
      expect(l2Depth(book).bids.single.qty, 10);
      expect(book.lastPrice, 10.5);
      expect(book.dayVolume, 20);
      expect(w.accounts['ACC:A']!.positions[eq]!.qty, 10020);
      expect(w.accounts['ACC:A']!.cash, closeTo(1000000 - 205, 1e-9));
      final full = submitOrder(w, mkt('C', 'SELL', 4));
      expect(full.status, 'FILLED');
      expect(full.fills.single.buyAccountId, 'ACC:A');
    });

    test('market order IOC remainder is cancelled', () {
      final w = world();
      var r = submitOrder(w, mkt('A', 'BUY', 5));
      expect(r.status, 'CANCELLED');
      expect(r.reason, 'Insufficient liquidity (IOC remainder cancelled)');
      expect(r.avgPrice, isNull);
      submitOrder(w, lim('B', 'SELL', 3, 10));
      r = submitOrder(w, mkt('A', 'BUY', 5));
      expect(r.status, 'PARTIAL');
      expect(r.filledQty, 3);
      expect(w.books[eq]!.bids, isEmpty);
    });

    test('market order with a book price uses the sweep estimate', () {
      final w = world();
      submitOrder(w, lim('B', 'BUY', 10, 9));
      final r = submitOrder(w, mkt('A', 'SELL', 4));
      expect(r.status, 'FILLED');
      expect(r.avgPrice, 9);
    });
  });

  group('iceberg', () {
    test('shows only the display clip and refills after a hit', () {
      final w = world();
      final r = submitOrder(
        w,
        IcebergOrderRequest(
          accountId: 'ACC:B',
          instrumentId: eq,
          side: 'SELL',
          qty: 100,
          price: 10,
          displaySize: 30,
        ),
      );
      expect(r.status, 'RESTING');
      final book = w.books[eq]!;
      expect(l2Depth(book).asks.single.qty, 30);
      expect(book.asks.single.orders.single.type, 'ICEBERG');
      expect(book.asks.single.orders.single.qty, 100);
      submitOrder(w, lim('C', 'SELL', 10, 10));
      final buy = submitOrder(w, mkt('A', 'BUY', 35));
      expect(buy.filledQty, 35);
      expect(buy.fills.map((f) => f.qty), [30, 5]);
      final ice = book.asks.single.orders.last;
      expect(ice.id, r.orderId);
      expect(ice.qty, 70);
      expect(ice.visibleQty, 30);
      expect(l2Depth(book).asks.single.qty, 35);
    });

    test('display is capped by the remaining quantity after a partial', () {
      final w = world();
      submitOrder(w, lim('B', 'BUY', 10, 10));
      final r = submitOrder(
        w,
        IcebergOrderRequest(
          accountId: 'ACC:A',
          instrumentId: eq,
          side: 'SELL',
          qty: 25,
          price: 10,
          displaySize: 50,
        ),
      );
      expect(r.status, 'PARTIAL');
      final o = w.books[eq]!.asks.single.orders.single;
      expect(o.qty, 15);
      expect(o.visibleQty, 15);
      expect(o.displaySize, 50);
      expect(o.filledQty, 10);
    });
  });

  group('cancel', () {
    CancelOrderRequest cancel(String a, String id, [String inst = eq]) =>
        CancelOrderRequest(
          accountId: 'ACC:$a',
          instrumentId: inst,
          orderId: id,
        );

    test('resting order, wrong owner, unknown order and unknown book', () {
      final w = world();
      final r = submitOrder(w, lim('A', 'BUY', 5, 9));
      expect(
        submitOrder(w, cancel('B', r.orderId)).reason,
        'Order belongs to another account',
      );
      expect(submitOrder(w, cancel('A', 'nope')).reason, 'Order not found');
      expect(submitOrder(w, cancel('A', 'x', 'NOPE')).reason, 'No order book');
      final c = submitOrder(w, cancel('A', r.orderId));
      expect(c.status, 'CANCELLED');
      expect(c.remainingQty, 5);
      expect(w.books[eq]!.bids, isEmpty);
    });

    test('pending stop orders can be cancelled by their owner only', () {
      final w = world();
      final s = submitOrder(
        w,
        StopLossOrderRequest(
          accountId: 'ACC:A',
          instrumentId: eq,
          side: 'SELL',
          qty: 7,
          stopPrice: 9.004,
          limitPrice: 8.996,
        ),
      );
      expect(s.status, 'STOP_PENDING');
      expect(s.remainingQty, 7);
      final stop = w.books[eq]!.stops.single;
      expect(stop.stopPrice, 9);
      expect(stop.limitPrice, 9);
      expect(stop.tag, 'PLAYER');
      expect(
        submitOrder(w, cancel('B', s.orderId)).reason,
        'Order belongs to another account',
      );
      final c = submitOrder(w, cancel('A', s.orderId));
      expect(c.status, 'CANCELLED');
      expect(c.remainingQty, 7);
      expect(w.books[eq]!.stops, isEmpty);
    });
  });
}
