import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/accounts/margin.dart';
import 'package:margin_call/engine/accounts/valuation.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const und = 'EQ:ACME';

/// Margin account M (init 60%, maint 50%) holding [qty] ACME on [cash].
Account mkMargin(InstWorld r, double qty, double cash, {String? lender}) {
  final id = addEntity(
    r.w,
    id: 'M',
    kind: 'AGENT',
    name: 'Mallory',
    economyId: 'US',
    cash: cash,
    margin: MarginPatch(
      enabled: true,
      initialRatio: 0.6,
      maintenanceRatio: 0.5,
      lenderBankCompanyId: lender,
    ),
  );
  final m = r.w.accounts[id]!;
  if (qty != 0) giveUnits(r.w, id, und, qty, 10);
  return m;
}

void bid(InstWorld r, String inst, double qty, double px, [String? who]) =>
    submitOrder(
      r.w,
      LimitOrderRequest(
        accountId: who ?? r.b,
        instrumentId: inst,
        side: 'BUY',
        qty: qty,
        price: px,
      ),
    );

Iterable<SimEvent> events(WorldState w, String type) =>
    w.events.where((e) => e.type == type);

void main() {
  test('runMarginChecks skips disabled, unlimited and bankrupt accounts', () {
    final r = instWorld();
    final w = r.w;
    bid(r, und, 100, 9);
    final m = mkMargin(r, 1000, -6000);
    final off = w.accounts[r.a]!..cash = -6000;
    giveUnits(w, r.a, und, 1000, 10);
    final unl = w.accounts[r.b]!
      ..unlimited = true
      ..cash = -6000
      ..margin.enabled = true;
    giveUnits(w, r.b, und, 1000, 10);
    m.status = 'BANKRUPT'; // enabled + in breach, but already wiped
    runMarginChecks(w);
    expect(off.status, 'ACTIVE');
    expect(unl.status, 'ACTIVE');
    expect(m.status, 'BANKRUPT');
    expect(w.counters.marginCalls, 0);
    expect(w.events, isEmpty);
  });

  test('breach: margin call, cancel resting orders, sell into the bid', () {
    final r = instWorld();
    final w = r.w;
    bid(r, und, 100, 9);
    final m = mkMargin(r, 0, 100000);
    bid(r, und, 10, 5, m.id); // resting order that must be pulled
    expect(w.books[und]!.bids.length, 2);
    giveUnits(w, m.id, und, 1000, 10);
    m.cash = -6000; // assets 10000, debt 6000 -> ratio 40% < 50%
    expect(balanceSheet(w, m).marginRatio, closeTo(0.4, 1e-12));
    runMarginChecks(w);
    expect(m.status, 'LIQUIDATING');
    expect(m.stats.marginCalls, 1);
    expect(w.counters.marginCalls, 1);
    final call = events(w, 'MARGIN_CALL').single;
    expect(call.severity, 'warn');
    expect(call.headline, contains('MARGIN CALL: Mallory at 40.0%'));
    expect(call.headline, contains('maintenance 50%'));
    final book = w.books[und]!;
    expect(
      book.bids.expand((l) => l.orders).any((o) => o.accountId == m.id),
      isFalse,
    );
    // Book depth 100 -> capped at 50% = 50 shares, sold at the 9 bid.
    expect(m.positions[und]!.qty, 950);
    expect(m.cash, closeTo(-6000 + 50 * 9, 1e-9));
    expect(m.stats.forcedLiquidationQty, 50);
    expect(m.stats.forcedLiquidationNotional, closeTo(450, 1e-9));
    expect(w.counters.forcedLiquidations, 1);
    expect(w.counters.forcedLiquidationNotional, closeTo(450, 1e-9));
    final fl = events(w, 'FORCED_LIQUIDATION').single;
    expect(fl.headline, contains('Mallory forced to sell 50 ACME @ 9.00'));
    // A second pass does not re-count the call but keeps liquidating.
    runMarginChecks(w);
    expect(m.stats.marginCalls, 1);
    expect(m.positions[und]!.qty, lessThan(950));
  });

  test('player-owned breach is critical', () {
    final r = instWorld();
    final w = r.w;
    final m = mkMargin(r, 1000, -6000);
    w.playerEntityId = m.ownerId;
    checkAccount(w, m);
    expect(events(w, 'MARGIN_CALL').single.severity, 'critical');
    // No bids: market sell fills nothing, so no FORCED_LIQUIDATION.
    expect(events(w, 'FORCED_LIQUIDATION'), isEmpty);
    expect(m.positions[und]!.qty, 1000);
    expect(w.counters.forcedLiquidations, 0);
  });

  test('recovery needs min(initial, maint*1.25); no debt resets at once', () {
    final r = instWorld();
    final w = r.w;
    // Healthy ratio 55% >= maint but < min(60%, 62.5%): stays LIQUIDATING.
    final m = mkMargin(r, 1000, -4500)
      ..status = 'LIQUIDATING'; // assets 10000 / debt 4500
    checkAccount(w, m);
    expect(m.status, 'LIQUIDATING');
    expect(w.counters.marginCalls, 0);
    m.cash = -3500; // 65% >= 60%
    checkAccount(w, m);
    expect(m.status, 'ACTIVE');
    // ACTIVE and healthy: nothing happens.
    checkAccount(w, m);
    expect(m.status, 'ACTIVE');
    // No debt at all (zero positions): LIQUIDATING resets to ACTIVE.
    m.positions.clear();
    m
      ..cash = 500
      ..status = 'LIQUIDATING';
    checkAccount(w, m);
    expect(m.status, 'ACTIVE');
    checkAccount(w, m); // already ACTIVE: no change
    expect(m.status, 'ACTIVE');
  });

  test('largest exposure first; stops once the target is reached', () {
    final r = instWorld();
    final w = r.w;
    final bond = addBond(w, 'BND:S', r.b);
    bid(r, und, 4000, 10);
    bid(r, bond.id, 4000, 100);
    final m = mkMargin(r, 1000, -6000); // ACME 10000 + bond 1000
    giveUnits(w, m.id, bond.id, 10, 100);
    final bs = balanceSheet(w, m);
    expect(bs.marginRatio, lessThan(0.5));
    checkAccount(w, m);
    // The ACME block (largest) covers the whole reduction; bond is left.
    expect(m.positions[und]?.qty ?? 0, 0);
    expect(m.positions[bond.id]!.qty, 10);
    expect(events(w, 'FORCED_LIQUIDATION').length, 1);
  });

  test('skips unlisted, halted, delisted, bookless; covers shorts', () {
    final r = instWorld();
    final w = r.w;
    addCompany(
      w,
      CompanyOpts(
        id: 'PRIV',
        name: 'Private',
        ticker: 'PRV',
        economyId: 'US',
        shares: 1000,
        price: 7,
        cash: 1000,
        listed: false,
      ),
    );
    final halted = addBond(w, 'BND:H', r.b)..halted = true;
    final gone = addBond(w, 'BND:D', r.b)..delisted = true;
    final nobook = addBond(w, 'BND:N', r.b);
    w.books.remove(nobook.id);
    final m = mkMargin(r, 0, 50000);
    for (final id in ['EQ:PRV', halted.id, gone.id, nobook.id]) {
      giveUnits(w, m.id, id, 100, 1);
    }
    m.positions['EQ:GHOST'] = Position(qty: 5, avgCost: 1, realizedPnl: 0);
    m.positions['EQ:ZERO'] = Position(qty: 0, avgCost: 1, realizedPnl: 0);
    // Short 100 ACME (value 1000) with asks from the public float.
    giveUnits(w, m.id, und, -100, 10);
    m.cash = 1000;
    m.positions[und]!.qty = -100;
    submitOrder(
      w,
      LimitOrderRequest(
        accountId: 'ACC:PUB:ACME',
        instrumentId: und,
        side: 'SELL',
        qty: 60,
        price: 11,
      ),
    );
    m.cash = -50000; // heavy debt: force a breach
    final before = {
      for (final id in [halted.id, gone.id, nobook.id, 'EQ:PRV'])
        id: m.positions[id]!.qty,
    };
    checkAccount(w, m);
    for (final e in before.entries) {
      expect(m.positions[e.key]!.qty, e.value, reason: e.key);
    }
    // Short is bought back: 50% of 60 visible = 30 shares at the 11 ask.
    expect(m.positions[und]!.qty, -70);
    expect(
      events(w, 'FORCED_LIQUIDATION').single.headline,
      contains('forced to buy back 30 ACME @ 11.00'),
    );
    expect(m.cash, closeTo(-50000 - 330, 1e-9));
  });

  test('long options are sold back to the dealer first', () {
    final r = instWorld();
    final w = r.w;
    final dealer = addEntity(
      w,
      id: 'DLR',
      kind: 'AGENT',
      name: 'Dealer',
      economyId: 'US',
      cash: 10000000,
    );
    addAgent(
      w,
      OptionsDeltaHedgerState(
        id: 'dlr',
        name: 'dlr',
        accountId: dealer,
        active: true,
        underlyingIds: [und],
        rebalanceThreshold: 1,
        maxOrderPerTick: 10,
        lastNetDelta: {},
        hedgeVolumeBought: 0,
        hedgeVolumeSold: 0,
      ),
    );
    w.vols[und] = VolState(
      underlyingId: und,
      baseVol: 0.3,
      volPerContract: 0.001,
      maxVol: 0.5,
      halfSpreadVol: 0.02,
      realizedVol: 0.2,
    );
    final s = listOptionSeries(w, und, [10], [ticksPerYear], ['CALL']).single;
    final m = mkMargin(r, 1000, -6000);
    m.options[s.id] = OptionPosition(seriesId: s.id, qty: 2, avgPremium: 1);
    m.options['SHORT'] = OptionPosition(seriesId: s.id, qty: -1, avgPremium: 1);
    final cash0 = m.cash;
    checkAccount(w, m);
    expect(m.options[s.id]?.qty ?? 0, 0);
    expect(m.cash, greaterThan(cash0));
    expect(w.accounts[dealer]!.options[s.id]!.qty, isNonZero);
  });

  group('wipeout and write-off', () {
    test('lender bank eats the call-loan loss', () {
      final r = instWorld();
      final w = r.w;
      bid(r, und, 5000, 9);
      final m = mkMargin(r, 1000, -12000, lender: 'BANK');
      final bank = w.companies['BANK']!;
      bank.bank!.callLoansFunded = 10000;
      final other0 = bank.accruals.otherIncome;
      expect(balanceSheet(w, m).equity, lessThan(0));
      checkAccount(w, m);
      // All 1000 sold at 9 -> cash -3000: the deficit is the loss.
      expect(m.positions[und]!.qty, 0);
      expect(bank.bank!.loanLosses, closeTo(3000, 1e-9));
      expect(bank.bank!.callLoansFunded, closeTo(7000, 1e-9));
      expect(bank.accruals.otherIncome, closeTo(other0 - 3000, 1e-9));
      expect(m.cash, 0);
      expect(m.status, 'BANKRUPT');
      expect(w.counters.bankruptcies, 1);
      final ev = events(w, 'ACCOUNT_BANKRUPT').single;
      expect(ev.severity, 'critical');
      expect(ev.headline, contains('3000 deficit written off by Bank'));
      runMarginChecks(w); // bankrupt accounts are skipped from now on
      expect(w.counters.bankruptcies, 1);
    });

    test('no lender: the clearing house absorbs the deficit', () {
      final r = instWorld();
      final w = r.w;
      bid(r, und, 5000, 9);
      final m = mkMargin(r, 1000, -12000);
      final sys = w.accounts[w.systemAccountId]!;
      final sys0 = sys.cash;
      checkAccount(w, m);
      expect(sys.cash, closeTo(sys0 - 3000, 1e-9));
      expect(m.cash, 0);
      expect(m.status, 'BANKRUPT');
      expect(
        events(w, 'ACCOUNT_BANKRUPT').single.headline,
        contains('written off by the clearing house'),
      );
    });

    test('unknown or empty lender id falls back; positive cash short wipe', () {
      for (final lender in ['', 'NOPE', 'ACME']) {
        final r = instWorld();
        final w = r.w;
        bid(r, und, 5000, 9);
        final m = mkMargin(r, 1000, -12000, lender: lender);
        final sys0 = w.accounts[w.systemAccountId]!.cash;
        checkAccount(w, m);
        expect(w.accounts[w.systemAccountId]!.cash, closeTo(sys0 - 3000, 1e-9));
        expect(m.status, 'BANKRUPT', reason: lender);
      }
      // Short squeezed past its collateral while cash stays positive: the
      // bank is the named lender but cash >= 0 -> clearing house pays.
      final r = instWorld();
      final w = r.w;
      final m = mkMargin(r, 0, 1000, lender: 'BANK');
      giveUnits(w, m.id, und, -200, 10);
      w.books[und]!.lastPrice = 30; // 6000 liability vs 1000 cash
      final sys0 = w.accounts[w.systemAccountId]!.cash;
      checkAccount(w, m);
      expect(m.status, 'LIQUIDATING'); // asks absent: nothing to buy
      expect(w.accounts[w.systemAccountId]!.cash, sys0);
    });
  });
}
