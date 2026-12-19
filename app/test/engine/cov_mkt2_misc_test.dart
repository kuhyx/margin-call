// shortableSupply per instrument kind, candle trimming, bank-run bankruptcy.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/agents/commercial.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/risk.dart';
import 'package:margin_call/engine/market/tape.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_realestate_test.dart' show addMbs, addPool;
import 'cov_inst_world.dart';
import 'cov_mkt2_pricing_test.dart' show pref;

void main() {
  test('shortable supply is the outstanding float of each instrument', () {
    final r = instWorld();
    final w = r.w;
    expect(shortableSupply(w, w.instruments['EQ:ACME']!), 1000000);
    final bond = addBond(w, 'BOND:1', r.a);
    expect(shortableSupply(w, bond), 1000);
    addPool(r);
    final mbs = addMbs(r, 'MBS:J', 0, 1)..unitsOutstanding = 321;
    expect(shortableSupply(w, mbs), 321);
    addEtf(w);
    final etf = w.instruments['ETF:X']! as EtfInstrument..unitsOutstanding = 55;
    expect(shortableSupply(w, etf), 55);
    final p = addInstrument(w, pref('PREF:1'));
    expect(shortableSupply(w, p), 100);
    final f = addFuture(
      w,
      id: 'FUT:1',
      symbol: 'F1',
      commodityId: 'OIL',
      economyId: 'US',
      expiryTick: 10,
      contractSize: 1,
      price: 5,
    );
    expect(shortableSupply(w, f), double.infinity);
  });

  test('candle history is trimmed to maxCandles, keeping the newest', () {
    final w = instWorld().w;
    w.config.maxCandles = 3;
    for (var t = 1; t <= 5; t++) {
      w.tick = t;
      recordCandle(w, 'EQ:ACME', 10 + t.toDouble(), 2);
    }
    final list = w.candles['EQ:ACME']!;
    expect(list.map((c) => c.tick), [3, 4, 5]);
    expect(list.last.close, 15);
    w.tick = 5;
    recordCandle(w, 'EQ:ACME', 20, 1);
    expect(list, hasLength(3));
    expect(list.last.high, 20);
    expect(list.last.volume, 3);
  });

  test('a run-hit bank with negative cash and no securities fails', () {
    final r = instWorld();
    final w = r.w..tick = 1; // not a day start: skip the confidence update
    final bank = w.companies['BANK']!;
    bank.bank!.runActive = true;
    w.accounts[bank.accountId]!.cash = -5000000; // < -2% of 80m deposits
    final agent = CommercialBankAIState(
      id: 'BK',
      name: 'bank ai',
      accountId: bank.accountId,
      active: true,
      companyId: 'BANK',
      callLoansBelowConfidence: 0,
      calledMaintenanceRatio: 0.5,
      loansCalled: true,
      fireSaleClip: 10,
    );
    stepBank(w, agent);
    expect(bank.status, isNot('ACTIVE'));
    expect(w.instruments[bank.equityId]!.delisted, isTrue);
  });
}
