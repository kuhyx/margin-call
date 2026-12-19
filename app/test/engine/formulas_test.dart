// Port of packages/engine/test/formulas.test.ts.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/rng.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';
import 'package:margin_call/engine/macro/central_bank.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

Matcher closeTo12(double v) => closeTo(v, 5e-13);

typedef Lob = ({WorldState w, String a, String b, String c, String d});

Lob lobWorld() {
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
  String mk(String id) {
    final acc = addEntity(
      w,
      id: id,
      kind: 'AGENT',
      name: id,
      economyId: 'US',
      cash: 1000000,
    );
    giveUnits(w, acc, 'EQ:ACME', 10000, 10);
    return acc;
  }

  return (w: w, a: mk('A'), b: mk('B'), c: mk('C'), d: mk('D'));
}

LimitOrderRequest lim(String acc, String side, double qty, double price) =>
    LimitOrderRequest(
      accountId: acc,
      instrumentId: 'EQ:ACME',
      side: side,
      qty: qty,
      price: price,
    );

MarketOrderRequest mkt(String acc, String side, double qty) =>
    MarketOrderRequest(
      accountId: acc,
      instrumentId: 'EQ:ACME',
      side: side,
      qty: qty,
    );

void main() {
  group('Taylor rule', () {
    test('r = r_neutral + pi + 0.5(pi - pi*) + 0.5 gap', () {
      final r = taylorRate(
        neutralRate: 0.02,
        inflation: 0.04,
        targetInflation: 0.02,
        outputGap: -0.02,
      );
      expect(r, closeTo12(0.02 + 0.04 + 0.5 * 0.02 + 0.5 * -0.02));
    });
    test('loan rate = base + credit spread', () {
      expect(loanRate(0.05, 0.03), closeTo12(0.08));
    });
  });

  group('Black-Scholes', () {
    const s = 100.0, k = 95.0, t = 0.5, r = 0.04, sigma = 0.3;
    Greeks bs(String type, double spot) => blackScholes(
      BsInput(type: type, S: spot, K: k, T: t, r: r, sigma: sigma),
    );
    final call = bs('CALL', s);
    final put = bs('PUT', s);
    test('satisfies put-call parity', () {
      expect(call.price - put.price, closeTo(s - k * fdExp(-r * t), 5e-7));
    });
    test('greeks are consistent', () {
      expect(call.delta - put.delta, closeTo(1, 5e-7));
      expect(call.gamma, closeTo(put.gamma, 5e-10));
      expect(call.vega, closeTo(put.vega, 5e-10));
      expect(call.delta, greaterThan(0.5));
      expect(call.gamma, greaterThan(0));
    });
    test('matches a finite-difference delta', () {
      const h = 0.01;
      final up = bs('CALL', s + h).price;
      final dn = bs('CALL', s - h).price;
      expect((up - dn) / (2 * h), closeTo(call.delta, 5e-5));
    });
  });

  group('storage cost', () {
    test('C0 + k / (1-u)^2 and explodes near full', () {
      expect(storageCostPerTick(0.01, 0.002, 0), closeTo12(0.012));
      expect(
        storageCostPerTick(0.01, 0.002, 0.5),
        closeTo12(0.01 + 0.002 / 0.25),
      );
      expect(
        storageCostPerTick(0.01, 0.002, 0.99),
        greaterThan(storageCostPerTick(0.01, 0.002, 0.9) * 50),
      );
      expect(storageCostPerTick(0.01, 0.002, 1).isFinite, isTrue);
    });
  });

  group('seeded RNG', () {
    test('is reproducible', () {
      final a = seedRng(42), b = seedRng(42);
      final xs = [for (var i = 0; i < 5; i++) rand(a)];
      final ys = [for (var i = 0; i < 5; i++) rand(b)];
      expect(xs, ys);
    });
  });

  group('limit order book', () {
    test('price-time priority with partial fills', () {
      final l = lobWorld();
      final w = l.w;
      submitOrder(w, lim(l.a, 'SELL', 100, 10.1));
      submitOrder(w, lim(l.b, 'SELL', 100, 10.1));
      submitOrder(w, lim(l.b, 'SELL', 100, 10.0));
      final res = submitOrder(w, mkt(l.c, 'BUY', 150));
      expect(res.filledQty, 150);
      expect(res.fills.map((f) => f.price).toList(), [10.0, 10.1]);
      final book = w.books['EQ:ACME']!;
      expect(bestAsk(book), closeTo(10.1, 0.005));
      final lvl = book.asks[0];
      expect(lvl.orders[0].accountId, l.a);
      expect(lvl.orders[0].qty, 50);
      expect(lvl.orders[1].accountId, l.b);
    });

    test('limit order rests and L2 depth aggregates levels', () {
      final l = lobWorld();
      final w = l.w;
      final r1 = submitOrder(w, lim(l.a, 'BUY', 100, 9.9));
      submitOrder(w, lim(l.b, 'BUY', 50, 9.9));
      expect(r1.status, 'RESTING');
      final d = l2Depth(w.books['EQ:ACME']!);
      expect(d.bids[0].price, closeTo(9.9, 0.005));
      expect(d.bids[0].qty, 150);
      final c = submitOrder(
        w,
        CancelOrderRequest(
          accountId: l.a,
          instrumentId: 'EQ:ACME',
          orderId: r1.orderId,
        ),
      );
      expect(c.status, 'CANCELLED');
      expect(l2Depth(w.books['EQ:ACME']!).bids[0].qty, 50);
    });

    test('iceberg shows only its clip and loses priority on refill', () {
      final l = lobWorld();
      final w = l.w;
      submitOrder(
        w,
        IcebergOrderRequest(
          accountId: l.a,
          instrumentId: 'EQ:ACME',
          side: 'SELL',
          qty: 300,
          price: 10,
          displaySize: 100,
        ),
      );
      submitOrder(w, lim(l.b, 'SELL', 100, 10));
      expect(l2Depth(w.books['EQ:ACME']!).asks[0].qty, 200);
      submitOrder(w, mkt(l.c, 'BUY', 150));
      final lvl = w.books['EQ:ACME']!.asks[0];
      expect(lvl.orders[0].accountId, l.b);
      expect(lvl.orders[0].qty, 50);
      expect(lvl.orders[1].accountId, l.a);
      expect(lvl.orders[1].qty, 200);
    });

    test('stop-loss triggers into a market sell once last trades through', () {
      final l = lobWorld();
      final w = l.w;
      final s = submitOrder(
        w,
        StopLossOrderRequest(
          accountId: l.d,
          instrumentId: 'EQ:ACME',
          side: 'SELL',
          qty: 100,
          stopPrice: 9.5,
        ),
      );
      expect(s.status, 'STOP_PENDING');
      submitOrder(w, lim(l.a, 'BUY', 500, 9.4));
      submitOrder(w, mkt(l.b, 'SELL', 50));
      expect(w.books['EQ:ACME']!.stops, isEmpty);
      expect(w.accounts[l.d]!.positions['EQ:ACME']!.qty, 9900);
      expect(bestBid(w.books['EQ:ACME']!), closeTo(9.4, 0.005));
    });
  });
}
