import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/etf.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

void main() {
  group('ETF errors', () {
    test('non-ETF ids are rejected', () {
      final r = instWorld();
      expect(
        () => createEtfUnits(r.w, r.a, 'EQ:ACME', 5, false),
        throwsCode('NOT_ETF'),
      );
      expect(
        () => redeemEtfUnits(r.w, r.a, 'EQ:ACME', 5, false),
        throwsCode('NOT_ETF'),
      );
    });
  });

  group('createEtfUnits', () {
    test('delivers the basket, charges the fee, mints units', () {
      final r = instWorld();
      final sponsor = addEtf(r.w);
      giveUnits(r.w, r.a, 'EQ:ACME', 120, 8);
      final cash0 = r.w.accounts[r.a]!.cash;
      // 12 units -> floored to 10 (creation unit 5); basket needs 100 sh.
      final n = createEtfUnits(r.w, r.a, 'ETF:X', 12, false);
      expect(n, 10);
      final ap = r.w.accounts[r.a]!;
      expect(ap.positions['EQ:ACME']!.qty, 20);
      expect(ap.positions['ETF:X']!.qty, 10);
      expect(ap.positions['ETF:X']!.avgCost, closeTo(100, 1e-12));
      expect(r.w.accounts[sponsor]!.positions['EQ:ACME']!.qty, 100);
      expect(r.w.accounts[sponsor]!.positions['EQ:ACME']!.avgCost, 8);
      final fee = 100.0 * 10 * 10 / 10000;
      expect(ap.cash, closeTo(cash0 - fee, 1e-9));
      expect(r.w.accounts[sponsor]!.cash, closeTo(fee, 1e-12));
      expect((r.w.instruments['ETF:X']! as EtfInstrument).unitsOutstanding, 10);
      final ev = r.w.events.last;
      expect(ev.type, 'ETF_CREATION');
      expect(ev.headline, '10 XETF units created at NAV 100.00');
      // A second creation blends into the existing ETF position.
      expect(createEtfUnits(r.w, r.a, 'ETF:X', 5, false), 0);
      giveUnits(r.w, r.a, 'EQ:ACME', 100, 8);
      r.w.instruments['EQ:ACME']!.referencePrice = 10;
      expect(createEtfUnits(r.w, r.a, 'ETF:X', 5, false), 5);
      expect(ap.positions['ETF:X']!.qty, 15);
    });

    test('returns 0 below one creation unit or without a basket', () {
      final r = instWorld();
      addEtf(r.w);
      giveUnits(r.w, r.a, 'EQ:ACME', 35, 8);
      expect(createEtfUnits(r.w, r.a, 'ETF:X', 4, false), 0);
      // 35 shares cover 3 units < one creation unit of 5.
      expect(createEtfUnits(r.w, r.a, 'ETF:X', 50, false), 0);
      expect(r.w.accounts[r.a]!.positions['ETF:X'], isNull);
      expect(r.w.events.where((e) => e.type == 'ETF_CREATION'), isEmpty);
    });

    test('buyBasket sources the missing shares from the order book', () {
      final r = instWorld();
      addEtf(r.w);
      giveUnits(r.w, r.b, 'EQ:ACME', 1000, 10);
      submitOrder(
        r.w,
        LimitOrderRequest(
          accountId: r.b,
          instrumentId: 'EQ:ACME',
          side: 'SELL',
          qty: 1000,
          price: 10,
        ),
      );
      giveUnits(r.w, r.a, 'EQ:ACME', 30, 10);
      final cash0 = r.w.accounts[r.a]!.cash;
      final n = createEtfUnits(r.w, r.a, 'ETF:X', 10, true);
      expect(n, 10);
      final ap = r.w.accounts[r.a]!;
      // held 30, needed 100 -> bought 70 at 10, then all 100 delivered.
      expect(ap.positions['EQ:ACME']!.qty, 0);
      expect(r.w.accounts[r.b]!.cash, closeTo(1000000 + 700, 1e-9));
      expect(ap.cash, closeTo(cash0 - 700 - 1, 1e-9));
      expect(ap.positions['ETF:X']!.qty, 10);
    });

    test('buyBasket skips legs already fully held', () {
      final r = instWorld();
      addEtf(r.w);
      giveUnits(r.w, r.a, 'EQ:ACME', 100, 10);
      expect(createEtfUnits(r.w, r.a, 'ETF:X', 10, true), 10);
      expect(r.w.books['EQ:ACME']!.lastPrice, isNull);
    });
  });

  group('redeemEtfUnits', () {
    test('returns the basket for ETF units', () {
      final r = instWorld();
      final sponsor = addEtf(r.w);
      giveUnits(r.w, r.a, 'EQ:ACME', 100, 10);
      createEtfUnits(r.w, r.a, 'ETF:X', 10, false);
      final n = redeemEtfUnits(r.w, r.a, 'ETF:X', 7, false);
      expect(n, 5);
      final ap = r.w.accounts[r.a]!;
      expect(ap.positions['ETF:X']!.qty, 5);
      expect(ap.positions['EQ:ACME']!.qty, 50);
      expect(r.w.accounts[sponsor]!.positions['EQ:ACME']!.qty, 50);
      expect((r.w.instruments['ETF:X']! as EtfInstrument).unitsOutstanding, 5);
      expect(r.w.events.last.type, 'ETF_REDEMPTION');
      expect(r.w.events.last.headline, '5 XETF units redeemed');
    });

    test('returns 0 when the AP holds less than a creation unit', () {
      final r = instWorld();
      addEtf(r.w);
      expect(redeemEtfUnits(r.w, r.a, 'ETF:X', 10, false), 0);
      giveUnits(r.w, r.a, 'ETF:X', 4, 100);
      expect(redeemEtfUnits(r.w, r.a, 'ETF:X', 10, false), 0);
      expect(r.w.accounts[r.a]!.positions['ETF:X']!.qty, 4);
    });

    test('sellBasket dumps the shares on the book; sponsor without leg', () {
      final r = instWorld();
      final sponsor = addEtf(r.w);
      giveUnits(r.w, r.a, 'ETF:X', 5, 100);
      giveUnits(r.w, r.b, 'EQ:ACME', 0, 10);
      r.w.accounts[r.b]!.cash = 100000;
      submitOrder(
        r.w,
        LimitOrderRequest(
          accountId: r.b,
          instrumentId: 'EQ:ACME',
          side: 'BUY',
          qty: 1000,
          price: 10,
        ),
      );
      expect(r.w.accounts[sponsor]!.positions['EQ:ACME'], isNull);
      final cash0 = r.w.accounts[r.a]!.cash;
      expect(redeemEtfUnits(r.w, r.a, 'ETF:X', 5, true), 5);
      final ap = r.w.accounts[r.a]!;
      expect(ap.positions['EQ:ACME']!.qty, 0);
      expect(ap.cash, closeTo(cash0 + 500, 1e-9));
      expect(r.w.accounts[r.b]!.positions['EQ:ACME']!.qty, 50);
      expect(markPrice(r.w, 'ETF:X'), closeTo(100, 1e-9));
    });
  });
}
