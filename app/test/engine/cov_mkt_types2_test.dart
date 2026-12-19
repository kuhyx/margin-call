// Round-trips agent states, timeline actions and a world with loans/swaps.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

Map<String, dynamic> viaJson(Map<String, Object?> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

void main() {
  test('market maker with etf arb targets round-trips', () {
    final mm = MarketMakerState(
      id: 'MM',
      name: 'mm',
      accountId: 'ACC:MM',
      active: true,
      quotes: [],
      etfArb: [
        EtfArbTarget(etfId: 'ETF:A', thresholdBps: 12.5, maxUnitsPerTick: 3),
      ],
    );
    final j = viaJson(mm.toJson());
    final back = AgentState.fromJson(j);
    expect(back, isA<MarketMakerState>());
    back as MarketMakerState;
    expect(back.etfArb.single.etfId, 'ETF:A');
    expect(back.etfArb.single.thresholdBps, 12.5);
    expect(back.etfArb.single.maxUnitsPerTick, 3);
    expect(jsonEncode(back.toJson()), jsonEncode(j));
  });

  test('unknown agent kind and timeline type throw', () {
    expect(() => AgentState.fromJson({'kind': 'X'}), throwsArgumentError);
    expect(() => TimelineAction.fromJson({'type': 'X'}), throwsArgumentError);
  });

  test('commodity flows action keeps production and consumption', () {
    for (final (p, c) in <(double?, double?)>[(5, 6), (null, null)]) {
      final a = CommodityFlowsAction(
        commodityId: 'OIL',
        production: p,
        consumption: c,
      );
      final j = viaJson(a.toJson());
      final b = TimelineAction.fromJson(j) as CommodityFlowsAction;
      expect(b.production, p);
      expect(b.consumption, c);
      expect(b.type, 'COMMODITY_FLOWS');
      expect(jsonEncode(b.toJson()), jsonEncode(j));
    }
  });

  test('world with loan, swap, stop order and property holdings', () {
    final w = emptyWorld(
      scenarioId: 't',
      scenarioName: 't',
      startYear: 2000,
      seed: 3,
      durationTicks: 10,
      numeraire: 'USD',
    );
    final acct = createAccount(
      w,
      id: 'A',
      ownerId: 'ENT:SYSTEM',
      name: 'a',
      economyId: 'NUM',
      cash: 10,
    );
    acct.properties['US'] = 2.5;
    w.loans['L'] = Loan(
      id: 'L',
      kind: 'TERM',
      lenderAccountId: 'A',
      borrowerAccountId: 'A',
      principal: 5,
      rateType: 'VARIABLE',
      fixedRate: 0,
      spread: 0.02,
      economyId: 'US',
      originationTick: 0,
      maturityTick: 10,
      seniority: 'SENIOR',
      covenants: Covenants(maxDebtToEbitda: 3),
      status: 'ACTIVE',
      interestPaid: 0,
    );
    w.swaps['S'] = SwapContract(
      id: 'S',
      kind: 'IRS',
      partyAAccountId: 'A',
      partyBAccountId: 'A',
      notional: 100,
      fixedRate: 0.03,
      economyId: 'US',
      strikeRate: 0,
      startTick: 0,
      maturityTick: 10,
      status: 'ACTIVE',
      netPaidToA: 0,
    );
    final book = w.books['X'] = createBook('X');
    book.stops.add(
      StopOrder(
        id: 'ST',
        accountId: 'A',
        instrumentId: 'X',
        side: 'BUY',
        stopPrice: 11,
        qty: 1,
        limitPrice: 12,
        seq: 1,
        tick: 0,
        tag: '',
      ),
    );
    final j = viaJson(w.toJson());
    final back = WorldState.fromJson(j);
    expect(back.loans['L']!.covenants.maxDebtToEbitda, 3);
    expect(back.swaps['S']!.kind, 'IRS');
    expect(back.accounts['A']!.properties['US'], 2.5);
    expect(back.books['X']!.stops.single.limitPrice, 12);
    expect(jsonEncode(back.toJson()), jsonEncode(j));
  });

  group('world helpers', () {
    WorldState mk() => emptyWorld(
      scenarioId: 't',
      scenarioName: 't',
      startYear: 2000,
      seed: 1,
      durationTicks: 10,
      numeraire: 'USD',
    );

    test('EngineError.toString', () {
      expect(EngineError('C', 'msg').toString(), 'EngineError(C): msg');
    });

    test('emit trims the event log to maxEvents', () {
      final w = mk();
      w.config.maxEvents = 3;
      for (var i = 0; i < 5; i++) {
        emit(w, 'T', 'h$i');
      }
      expect(w.events.map((e) => e.headline), ['h2', 'h3', 'h4']);
    });

    test('getters throw EngineError for unknown ids', () {
      final w = mk();
      expect(() => getEconomy(w, 'ZZ'), throwsA(isA<EngineError>()));
      expect(
        () => getEconomy(w, 'ZZ'),
        throwsA(predicate((e) => e is EngineError && e.code == 'NO_ECONOMY')),
      );
      expect(() => numeraireEconomy(w), throwsA(isA<EngineError>()));
      expect(getEntity(w, 'ENT:SYSTEM').kind, 'SYSTEM');
      expect(
        () => getEntity(w, 'ENT:ZZ'),
        throwsA(predicate((e) => e is EngineError && e.code == 'NO_ENTITY')),
      );
      addEconomy(
        w,
        EconomyOpts(id: 'US', name: 'US', currency: 'USD', isNumeraire: true),
      );
      expect(getEconomy(w, 'US').id, 'US');
      expect(numeraireEconomy(w).id, 'US');
    });

    test('createAccount rejects duplicates; positionQty', () {
      final w = mk();
      expect(
        () => createAccount(
          w,
          id: systemAccount,
          ownerId: 'x',
          name: 'n',
          economyId: 'NUM',
          cash: 0,
        ),
        throwsA(predicate((e) => e is EngineError && e.code == 'DUP_ACCOUNT')),
      );
      final a = w.accounts[systemAccount]!;
      expect(positionQty(a, 'X'), 0);
      a.positions['X'] = Position(qty: 4, avgCost: 1, realizedPnl: 0);
      expect(positionQty(a, 'X'), 4);
    });

    test('MarginPatch.merge keeps the lender unless overridden', () {
      const base = MarginPatch(lenderBankCompanyId: 'BANK', enabled: true);
      final kept = base.merge(const MarginPatch(initialRatio: 0.5));
      expect(kept.lenderBankCompanyId, 'BANK');
      expect(kept.enabled, true);
      expect(kept.initialRatio, 0.5);
      final cleared = base.merge(const MarginPatch(lenderBankCompanyId: null));
      expect(cleared.lenderBankCompanyId, isNull);
      final t = kept.applyTo(cashMargin());
      expect(t.lenderBankCompanyId, 'BANK');
      expect(t.initialRatio, 0.5);
    });
  });
}
