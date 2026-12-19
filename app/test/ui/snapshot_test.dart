import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/snapshot.dart';

import 'helpers.dart';

void main() {
  test('fresh crash-1929: rows, player, objectives, lenders', () {
    final w = world('crash-1929');
    final s = snap(w);
    expect(s.scenarioName, w.scenarioName);
    expect(s.tick, 0);
    expect(s.maxTicks, w.durationTicks);
    expect(s.done, isFalse);
    expect(s.selected, s.instruments.first.id);
    expect(s.selectedRow!.id, s.selected);
    expect(s.depth, isNotNull);
    expect(s.candles, isEmpty);
    expect(s.instruments.first.change, 0);
    expect(s.player.cash, w.accounts[playerAccountId(w)]!.cash);
    expect(s.player.status, 'ACTIVE');
    expect(s.objectives, hasLength(3));
    expect(s.objectives.every((o) => !o.reached), isTrue);
    expect(s.lenders.single.name, w.companies['BUS']!.name);
    expect(s.optionables, isEmpty);
    expect(s.companies.map((c) => c.id), ['BUS', 'RCA', 'USS']);
    expect(s.companies.first.controlled, isFalse);
  });

  test('an unknown selection falls back; no instruments -> null', () {
    final w = world('crash-1929');
    expect(snap(w, 'NOPE').selected, snap(w).selected);
    for (final i in w.instruments.values) {
      i.listed = false;
    }
    final s = snap(w, 'NOPE');
    expect(s.instruments, isEmpty);
    expect(s.selected, isNull);
    expect(s.selectedRow, isNull);
    expect(s.depth, isNull);
    expect(s.candles, isEmpty);
  });

  test('after trading: candles capped at 240, positions, events', () {
    final w = world('crash-1929');
    final id = snap(w).instruments.last.id;
    final acct = playerAccountId(w);
    giveUnits(w, acct, id, 10, 1);
    w.accounts[acct]!.positions['GONE'] = Position(
      qty: 2,
      avgCost: 5,
      realizedPnl: 0,
    );
    w.accounts[acct]!.positions['FLAT'] = Position(
      qty: 0,
      avgCost: 5,
      realizedPnl: 0,
    );
    w.candles[id] = [
      for (var t = 0; t < 300; t++)
        Candle(tick: t, open: 10, high: 11, low: 9, close: 10, volume: 1),
    ];
    w.companies['RCA']!.equityId = 'EQ:MISSING';
    for (var i = 0; i < 70; i++) {
      emit(w, 'TEST', 'event $i');
    }
    final s = snap(w, id);
    expect(s.candles, hasLength(240));
    expect(s.candles.first.tick, 60);
    final row = s.instruments.firstWhere((i) => i.id == id);
    expect(row.held, 10);
    final pos = s.positions.firstWhere((p) => p.id == id);
    expect(pos.qty, 10);
    final gone = s.positions.firstWhere((p) => p.id == 'GONE');
    expect(gone.symbol, 'GONE');
    expect(gone.price, 0);
    expect(gone.pnl, -10);
    expect(s.positions.any((p) => p.id == 'FLAT'), isFalse);
    expect(s.events, hasLength(60));
    expect(s.events.first.headline, 'event 69');
    expect(s.companies.firstWhere((c) => c.id == 'RCA').price, 0);
  });

  test('loans: fixed and variable rates; only the player active ones', () {
    final w = world('crash-1929');
    final bank = snap(w).lenders.single.id;
    final r = dispatch(
      w,
      BorrowCommand(lenderAccountId: bank, principal: 1000),
    );
    expect(r.ok, isTrue);
    final loan = w.loans.values.single;
    var s = snap(w);
    expect(s.loans.single.id, loan.id);
    expect(s.loans.single.principal, 1000);
    final base = w.economies[loan.economyId]!.baseRate;
    expect(
      s.loans.single.rate,
      loan.rateType == 'FIXED' ? loan.fixedRate : base + loan.spread,
    );
    loan
      ..rateType = 'FIXED'
      ..fixedRate = 0.123;
    expect(snap(w).loans.single.rate, 0.123);
    loan
      ..rateType = 'VARIABLE'
      ..economyId = 'NOWHERE';
    expect(snap(w).loans.single.rate, loan.spread);
    loan.status = 'REPAID';
    s = snap(w);
    expect(s.loans, isEmpty);
  });

  test('options: optionables, quotes, expired series hidden', () {
    final w = world('gamma-squeeze-2021');
    var s = snap(w);
    expect(s.optionables.single.id, 'EQ:GME');
    expect(s.optionables.single.name, w.instruments['EQ:GME']!.symbol);
    expect(s.optionables.single.price, markPrice(w, 'EQ:GME'));
    final r = dispatch(
      w,
      TradeOptionCommand(
        underlyingId: 'EQ:GME',
        optionType: 'CALL',
        strike: 20,
        expiryTick: 40,
        side: 'BUY',
        contracts: 1,
      ),
    );
    expect(r.ok, isTrue, reason: '$r');
    s = snap(w);
    final o = s.options.single;
    expect(o.type, 'CALL');
    expect(o.strike, 20);
    expect(o.expiryTick, 40);
    expect(o.held, 1);
    expect(o.ask, greaterThan(o.bid));
    expect(o.delta, inInclusiveRange(0, 1));
    w.options.values.single.expired = true;
    expect(snap(w).options, isEmpty);
    (w.agents.whereType<OptionsDeltaHedgerState>().first.underlyingIds).add(
      'EQ:NONE',
    );
    final ghost = snap(w).optionables.last;
    expect(ghost.name, 'EQ:NONE');
    expect(ghost.price, 0);
  });

  test('an unknown scenario id has no objectives', () {
    final w = world('crash-1929')..scenarioId = 'custom';
    expect(snap(w).objectives, isEmpty);
  });
}
