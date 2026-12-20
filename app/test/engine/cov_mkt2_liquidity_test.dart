// MarketMaker NAV anchoring and ETF premium/discount arbitrage.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/agents/liquidity.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const acme = 'EQ:ACME';
const etfId = 'ETF:X';

LimitOrderRequest limit(
  String acct,
  String inst,
  String side,
  double qty,
  double px,
) => LimitOrderRequest(
  accountId: acct,
  instrumentId: inst,
  side: side,
  qty: qty,
  price: px,
  tag: 'AGENT',
);

MarketMakerState mm(
  String acct, {
  List<MarketMakerQuote> quotes = const [],
  List<EtfArbTarget> arb = const [],
}) => MarketMakerState(
  id: 'MM',
  name: 'mm',
  accountId: acct,
  active: true,
  quotes: quotes,
  etfArb: arb,
);

double pos(WorldState w, String acct, String inst) =>
    w.accounts[acct]!.positions[inst]?.qty ?? 0.0;

/// ACME ref 10, ETF = 10 ACME per unit (NAV 100); returns (world, mm account).
({InstWorld r, String m}) setup() {
  final r = instWorld();
  addEtf(r.w);
  final m = addEntity(
    r.w,
    id: 'MM',
    kind: 'AGENT',
    name: 'MM',
    economyId: 'US',
    cash: 1000000,
  );
  giveUnits(r.w, r.a, acme, 10000, 10);
  return (r: r, m: m);
}

void main() {
  group('NAV anchor', () {
    test('quotes blend last price toward the ETF NAV by fairWeight', () {
      final s = setup();
      final w = s.r.w;
      w.instruments[etfId]!.referencePrice = 90; // last = 90, NAV = 100
      final agent = mm(
        s.m,
        quotes: [
          MarketMakerQuote(
            instrumentId: etfId,
            levels: 1,
            sizePerLevel: 3,
            halfSpreadBps: 100,
            levelStepBps: 10,
            maxInventory: 100,
            inventorySkew: 0,
            targetInventory: null,
            anchor: 'NAV',
            fairWeight: 0.5,
            withdrawBeforeExpiry: 0,
            minHalfSpread: 0.01,
          ),
        ],
      );
      giveUnits(w, s.m, etfId, 50, 100); // inventory to sell from
      expect(etfNav(w, w.instruments[etfId]! as EtfInstrument), 100);
      stepMarketMaker(w, agent);
      final book = w.books[etfId]!;
      // ref = 90 + (100 - 90) * 0.5 = 95; half = 95 * 1% = 0.95
      expect(bestBid(book), closeTo(94.05, 0.011));
      expect(bestAsk(book), closeTo(95.95, 0.011));
      expect(book.bids.single.orders.single.qty, 3);
    });
  });

  group('ETF arbitrage', () {
    test('premium: buys the basket, creates units and sells the ETF', () {
      final s = setup();
      final w = s.r.w;
      final etf = w.instruments[etfId]! as EtfInstrument;
      submitOrder(w, limit(s.r.a, acme, 'SELL', 1000, 10));
      submitOrder(w, limit(s.r.b, etfId, 'BUY', 100, 105));
      final agent = mm(
        s.m,
        arb: [
          EtfArbTarget(etfId: etfId, thresholdBps: 50, maxUnitsPerTick: 12),
        ],
      );
      stepMarketMaker(w, agent);
      // 12 units floored to the creation unit (5): 10 units, 100 ACME bought.
      expect(etf.unitsOutstanding, 10);
      expect(pos(w, s.m, acme), 0);
      expect(pos(w, s.r.a, acme), 10000 - 100);
      expect(pos(w, s.m, etfId), 0);
      expect(pos(w, s.r.b, etfId), 10);
      expect(pos(w, 'ACC:SPON', acme), 100);
      // -1000 basket, -1 fee (10bp of 1000 NAV), +1050 ETF sale.
      expect(w.accounts[s.m]!.cash, closeTo(1000000 - 1000 - 1 + 1050, 1e-6));
    });

    test('premium below the threshold or without basket supply: no-op', () {
      final s = setup();
      final w = s.r.w;
      final etf = w.instruments[etfId]! as EtfInstrument;
      final agent = mm(
        s.m,
        arb: [
          EtfArbTarget(etfId: etfId, thresholdBps: 500, maxUnitsPerTick: 10),
        ],
      );
      submitOrder(w, limit(s.r.b, etfId, 'BUY', 100, 101));
      stepMarketMaker(w, agent); // 101 < 100 + 5%
      expect(etf.unitsOutstanding, 0);
      // Big premium, but nobody sells ACME: no units made, no ETF sold.
      submitOrder(w, limit(s.r.b, etfId, 'BUY', 100, 120));
      stepMarketMaker(w, agent);
      expect(etf.unitsOutstanding, 0);
      expect(pos(w, s.m, etfId), 0);
      expect(w.accounts[s.m]!.cash, 1000000);
    });

    test('discount: buys the ETF, redeems it and sells the basket', () {
      final s = setup();
      final w = s.r.w;
      // Seller B holds 20 ETF units (backed by sponsor's basket).
      final etf = (w.instruments[etfId]! as EtfInstrument)
        ..unitsOutstanding = 20;
      giveUnits(w, s.r.b, etfId, 20, 100);
      giveUnits(w, 'ACC:SPON', acme, 200, 10);
      submitOrder(w, limit(s.r.b, etfId, 'SELL', 20, 95));
      submitOrder(w, limit(s.r.a, acme, 'BUY', 500, 10));
      final agent = mm(
        s.m,
        arb: [
          EtfArbTarget(etfId: etfId, thresholdBps: 100, maxUnitsPerTick: 10),
        ],
      );
      stepMarketMaker(w, agent);
      expect(etf.unitsOutstanding, 10);
      expect(pos(w, s.r.b, etfId), 10);
      expect(pos(w, s.m, etfId), 0);
      expect(pos(w, 'ACC:SPON', acme), 100);
      expect(pos(w, s.m, acme), 0); // basket sold into A's bid
      expect(pos(w, s.r.a, acme), 10000 + 100);
      // pays 950 for the ETF, receives 1000 for the basket.
      expect(w.accounts[s.m]!.cash, closeTo(1000000 - 950 + 1000, 1e-6));
    });

    test('unknown or non-ETF targets and empty baskets are skipped', () {
      final s = setup();
      final w = s.r.w;
      final agent = mm(
        s.m,
        arb: [
          EtfArbTarget(etfId: 'ETF:NONE', thresholdBps: 1, maxUnitsPerTick: 5),
          EtfArbTarget(etfId: acme, thresholdBps: 1, maxUnitsPerTick: 5),
        ],
      );
      stepMarketMaker(w, agent);
      (w.instruments[etfId]! as EtfInstrument).basket = [];
      agent.etfArb = [
        EtfArbTarget(etfId: etfId, thresholdBps: 1, maxUnitsPerTick: 5),
      ];
      submitOrder(w, limit(s.r.b, etfId, 'BUY', 10, 150));
      stepMarketMaker(w, agent);
      expect(w.accounts[s.m]!.cash, 1000000);
      expect(pos(w, s.m, etfId), 0);
    });
  });
}
