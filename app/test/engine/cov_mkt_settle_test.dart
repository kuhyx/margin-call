// Stop triggers, settlement, hooks, position accounting and transfers.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_mkt_exchange_test.dart' show eq, lim, mkt, world;

StopLossOrderRequest stopOrder(
  String a,
  String side,
  double qty,
  double stop, [
  double? limit,
]) => StopLossOrderRequest(
  accountId: 'ACC:$a',
  instrumentId: eq,
  side: side,
  qty: qty,
  stopPrice: stop,
  limitPrice: limit,
);

double held(WorldState w, String a) =>
    w.accounts['ACC:$a']!.positions[eq]?.qty ?? 0;

void main() {
  tearDown(() => setExchangeHooks());

  group('stops', () {
    test('sell stop triggers on a trade at the stop and sells at market', () {
      final w = world();
      submitOrder(w, lim('C', 'BUY', 500, 9));
      submitOrder(w, stopOrder('A', 'SELL', 100, 9));
      expect(w.books[eq]!.stops, hasLength(1));
      final r = submitOrder(w, mkt('B', 'SELL', 100));
      expect(r.filledQty, 100);
      expect(w.books[eq]!.stops, isEmpty);
      expect(held(w, 'A'), 9900);
      expect(held(w, 'C'), 10200);
      expect(w.books[eq]!.dayVolume, 200);
    });

    test('stop with limit rests its unfilled remainder', () {
      final w = world();
      submitOrder(w, lim('C', 'BUY', 100, 9));
      submitOrder(w, stopOrder('A', 'SELL', 1000, 9, 8.9));
      submitOrder(w, mkt('B', 'SELL', 100));
      final book = w.books[eq]!;
      expect(book.stops, isEmpty);
      final ask = book.asks.single.orders.single;
      expect(ask.accountId, 'ACC:A');
      expect(ask.price, 8.9);
      expect(ask.qty, 1000);
      expect(ask.type, 'LIMIT');
    });

    test('buy stop only covers an existing short', () {
      final w = world();
      giveUnits(w, 'ACC:C', eq, -50, 10);
      submitOrder(w, stopOrder('C', 'BUY', 100, 11));
      submitOrder(w, lim('A', 'SELL', 10, 11));
      submitOrder(w, lim('A', 'SELL', 100, 12));
      expect(held(w, 'C'), -50);
      submitOrder(w, mkt('B', 'BUY', 10));
      expect(w.books[eq]!.stops, isEmpty);
      // 50 bought back (capped at the short), not the 100 requested
      expect(held(w, 'C'), 0);
      expect(w.accounts['ACC:C']!.positions.containsKey(eq), isTrue);
    });

    test('stop without a position or account is dropped silently', () {
      final w = world();
      addEntity(w, id: 'Z', kind: 'AGENT', name: 'Z', economyId: 'US', cash: 1);
      submitOrder(w, stopOrder('A', 'SELL', 5, 9));
      submitOrder(w, stopOrder('B', 'SELL', 5, 9));
      submitOrder(
        w,
        StopLossOrderRequest(
          accountId: 'ACC:Z',
          instrumentId: eq,
          side: 'SELL',
          qty: 5,
          stopPrice: 9,
        ),
      );
      w.accounts.remove('ACC:A');
      submitOrder(w, lim('C', 'BUY', 20, 9));
      submitOrder(w, mkt('B', 'SELL', 1));
      expect(w.books[eq]!.stops, isEmpty);
      // B's stop sold 5 more, Z's stop opened nothing
      expect(held(w, 'B'), 10000 - 6);
      expect(w.accounts['ACC:Z']!.positions, isEmpty);
    });

    test('processStops is a no-op without a book, last price or stops', () {
      final w = world();
      processStops(w, 'NOPE');
      processStops(w, eq);
      submitOrder(w, stopOrder('A', 'SELL', 5, 9));
      processStops(w, eq);
      expect(w.books[eq]!.stops, hasLength(1));
    });
  });

  group('settlement', () {
    test('hooks see every fill; canFill caps quantities', () {
      final w = world();
      final seen = <double>[];
      setExchangeHooks(
        onFill: (w, f) => seen.add(f.qty),
        canFill: (w, resting, qty, price) => qty > 4 ? 4 : qty,
      );
      submitOrder(w, lim('B', 'SELL', 10, 10));
      final r = submitOrder(w, mkt('A', 'BUY', 6));
      expect(seen, [4, 2]);
      expect(r.filledQty, 6);
      expect(r.status, 'FILLED');
    });

    test('negative prices are counted; recent fills are trimmed', () {
      final w = world();
      w.config.maxRecentFills = 2;
      final f = addFuture(
        w,
        id: 'FUT:OIL',
        symbol: 'OIL',
        commodityId: 'OIL',
        economyId: 'US',
        expiryTick: 99,
        contractSize: 100,
        price: 5,
      );
      giveUnits(w, 'ACC:A', f.id, 10, 5);
      for (var i = 0; i < 3; i++) {
        submitOrder(
          w,
          LimitOrderRequest(
            accountId: 'ACC:B',
            instrumentId: f.id,
            side: 'BUY',
            qty: 1,
            price: -5,
          ),
        );
        submitOrder(
          w,
          LimitOrderRequest(
            accountId: 'ACC:A',
            instrumentId: f.id,
            side: 'SELL',
            qty: 1,
            price: -5,
          ),
        );
      }
      expect(w.counters.negativePriceTrades, 3);
      expect(w.recentFills, hasLength(2));
      expect(w.recentFills.last.price, -5);
      expect(w.candles[f.id]!.single.volume, 3);
      expect(w.accounts['ACC:A']!.cash, 1000000 + 3 * -5 * 1 * 100);
    });

    test('average cost, realized pnl and flipping through zero', () {
      final w = world();
      final inst = w.instruments[eq]!;
      final a = w.accounts['ACC:A']!;
      a.positions.clear();
      expect(applyPositionChange(w, a, inst, 10, 10), 0);
      expect(applyPositionChange(w, a, inst, 10, 12), 0);
      expect(a.positions[eq]!.avgCost, 11);
      expect(applyPositionChange(w, a, inst, -5, 13), 10);
      expect(a.positions[eq]!.qty, 15);
      // sell 20: closes 15 (+30), opens 5 short at 14
      expect(applyPositionChange(w, a, inst, -20, 14), 45);
      expect(a.positions[eq]!.qty, -5);
      expect(a.positions[eq]!.avgCost, 14);
      expect(applyPositionChange(w, a, inst, 5, 12), 10);
      expect(a.positions[eq]!.qty, 0);
      expect(a.positions[eq]!.realizedPnl, 65);
      expect(a.stats.realizedGainsYtd, 65);
      final b = w.accounts['ACC:B']!;
      b.positions.clear();
      applyPositionChange(w, b, inst, 1, 10);
      expect(applyPositionChange(w, b, inst, -1, 10), 0);
      expect(b.positions.containsKey(eq), isFalse);
    });

    test('realized gains feed the company accruals by jurisdiction', () {
      final w = world();
      addCompany(
        w,
        CompanyOpts(
          id: 'HOLD',
          name: 'Hold',
          ticker: 'HLD',
          economyId: 'US',
          shares: 1000,
          price: 5,
          cash: 1000,
          kind: 'HOLDING',
          jurisdiction: 'HOLDING_HAVEN',
        ),
      );
      final hold = w.companies['HOLD']!;
      final inst = w.instruments[eq]! as EquityInstrument;
      giveUnits(w, hold.accountId, eq, 150000, 10);
      final h = w.accounts[hold.accountId]!;
      // gain: exempt in a holding haven
      applyPositionChange(w, h, inst, -10, 12);
      expect(hold.accruals.exemptGains, 20);
      expect(hold.accruals.realizedGains, 0);
      // loss on a >=10% stake (still 149990 held): exempt as well
      applyPositionChange(w, h, inst, -10, 9);
      expect(hold.accruals.exemptGains, 10);
      // loss on a small stake is taxable
      giveUnits(w, hold.accountId, eq, 100, 10);
      applyPositionChange(w, h, inst, -10, 9);
      expect(hold.accruals.realizedGains, -10);
      expect(hold.accruals.exemptGains, 10);
      // a normal operating company always accrues
      final acme = w.companies['ACME']!;
      final acct = w.accounts[acme.accountId]!;
      giveUnits(w, acme.accountId, eq, 10, 10);
      applyPositionChange(w, acct, inst, -10, 11);
      expect(acme.accruals.realizedGains, 10);
    });

    test('transferUnits moves cash and units, tracking short interest', () {
      final w = world();
      final inst = w.instruments[eq]!;
      final before = inst.shortInterest;
      transferUnits(w, eq, 'ACC:A', 'ACC:B', 0, 10);
      expect(held(w, 'A'), 10000);
      transferUnits(w, eq, 'ACC:A', 'ACC:B', 100, 10);
      expect(held(w, 'A'), 9900);
      expect(held(w, 'B'), 10100);
      expect(w.accounts['ACC:B']!.cash, 1000000 - 1000);
      expect(w.accounts['ACC:A']!.cash, 1000000 + 1000);
      expect(inst.shortInterest, before);
      transferUnits(w, eq, 'ACC:A', 'ACC:C', 10050, 10);
      expect(held(w, 'A'), -150);
      expect(inst.shortInterest, before + 150);
      transferUnits(w, eq, 'ACC:C', 'ACC:A', 200, 10);
      expect(held(w, 'A'), 50);
      expect(inst.shortInterest, before);
    });
  });
}
