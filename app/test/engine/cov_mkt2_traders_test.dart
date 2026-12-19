// CDS strategy legs of the value fund and the momentum trailing stop.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/agents/traders.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';
import 'cov_mkt_exchange_test.dart' as ex;

FundamentalValueFundState fund(String acct, List<CdsStrategyLeg> legs) =>
    FundamentalValueFundState(
      id: 'F',
      name: 'fund',
      accountId: acct,
      active: true,
      targets: [],
      beliefs: {},
      cdsStrategy: legs,
    );

CdsStrategyLeg leg(double maxBps) => CdsStrategyLeg(
  referenceCompanyId: 'ACME',
  notional: 1000,
  maxSpreadBps: maxBps,
  bought: false,
);

MomentumChaserState chaser(String acct, {double hype = 0.1}) =>
    MomentumChaserState(
      id: 'M',
      name: 'mom',
      accountId: acct,
      active: true,
      instrumentIds: [ex.eq],
      lookbackTicks: 5,
      entryThreshold: 0.05,
      clip: 30,
      maxPosition: 1000,
      hype: hype,
      hypeDecayPerDay: 0,
      trailingStop: 0.1,
      allowShort: false,
      peakPrice: {},
    );

void main() {
  group('value fund CDS strategy', () {
    test('keeps a contract quoted within the max spread', () {
      final r = instWorld();
      final l = leg(100);
      stepValueFund(r.w, fund(r.a, [l]));
      expect(l.bought, isTrue);
      final k = r.w.cds.values.single;
      expect(k.buyerAccountId, r.a);
      expect(k.sellerAccountId, r.w.companies['BANK']!.accountId);
      expect(k.spreadBps, 60);
      expect(k.notional, 1000);
    });

    test('drops a contract quoted above the max spread', () {
      final r = instWorld();
      final l = leg(50);
      stepValueFund(r.w, fund(r.a, [l]));
      expect(l.bought, isFalse);
      expect(r.w.cds, isEmpty);
    });

    test('no protection seller in the world is tolerated', () {
      final w = ex.world(); // no bank or insurer
      final l = leg(1000);
      expect(() => stepValueFund(w, fund('ACC:A', [l])), returnsNormally);
      expect(l.bought, isFalse);
      expect(w.cds, isEmpty);
    });
  });

  group('momentum trailing stop', () {
    test('sells up to two clips once price falls below the trailing peak', () {
      final w = ex.world();
      submitOrder(w, ex.lim('C', 'BUY', 500, 10));
      giveUnits(w, 'ACC:A', ex.eq, 100, 10);
      final a = chaser('ACC:A')..peakPrice[ex.eq] = 12; // 10 < 12 * 0.9
      stepMomentum(w, a);
      expect(a.peakPrice[ex.eq], 12);
      expect(w.accounts['ACC:A']!.positions[ex.eq]!.qty, 40); // 100 - 2 * 30
      expect(w.accounts['ACC:C']!.positions[ex.eq]!.qty, 10000 + 60);
    });

    test('high hype or a small drawdown keeps the position', () {
      final w = ex.world();
      submitOrder(w, ex.lim('C', 'BUY', 500, 10));
      giveUnits(w, 'ACC:A', ex.eq, 100, 10);
      stepMomentum(w, chaser('ACC:A', hype: 0.5)..peakPrice[ex.eq] = 12);
      expect(w.accounts['ACC:A']!.positions[ex.eq]!.qty, 100);
      stepMomentum(w, chaser('ACC:A')..peakPrice[ex.eq] = 10.5);
      expect(w.accounts['ACC:A']!.positions[ex.eq]!.qty, 100);
    });
  });
}
