import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

void main() {
  group('runQuarterEnd', () {
    test('books statements and picks up equity-method income', () {
      final w = corpWorld()..tick = 240;
      final t = corpCompany(w, 'T'); // revenue 30m, EBITDA margin 20%
      final h = corpCompany(w, 'H', assets: 0, revenue: 0);
      final dead = corpCompany(w, 'D', assets: 0, revenue: 0)
        ..status = 'BANKRUPT';
      final t2 = corpCompany(w, 'T2')..status = 'BANKRUPT';
      final h2 = corpCompany(w, 'H2', assets: 0, revenue: 0);
      giveFloatTo(w, t, h.accountId, 0.3); // company owner, active
      giveFloatTo(w, t, playerAcct(w), 0.25); // owner is not a company
      giveFloatTo(w, t, dead.accountId, 0.25); // owner has no statement
      giveFloatTo(w, t2, h2.accountId, 0.25); // investee has no statement
      t.accruals.otherIncome = 1000;
      runQuarterEnd(w);
      // revenue 7.5m, EBITDA 1.5m, D&A 312.5k, EBIT 1.1875m.
      final st = t.statements.single;
      expect(st.label, '1985 Q4');
      expect(st.revenue, 7500000);
      expect(st.ebitda, 1500000);
      expect(st.depreciation, 312500);
      expect(st.ebit, 1187500);
      expect(st.otherIncome, 1000);
      expect(st.tax, closeTo(1188500 * 0.25, 1e-6));
      expect(st.netIncome, closeTo(1188500 * 0.75, 1e-6));
      expect(w.events.any((e) => e.type == 'TAX'), isTrue);
      final pick = h.statements.single;
      expect(pick.equityMethodIncome, closeTo(0.3 * st.netIncome, 1e-6));
      expect(pick.netIncome, closeTo(pick.equityMethodIncome, 1e-6));
      expect(h2.statements.single.equityMethodIncome, 0);
      expect(dead.statements, isEmpty);
      expect(h.retainedEarnings, closeTo(pick.netIncome, 1e-6));
      expect(t.accruals.otherIncome, 0);
      expect(t.revenueRunRate, closeTo(30e6 * 1.005, 1e-6));
    });

    test('losses carry forward and the statement list is capped', () {
      final w = corpWorld()..tick = 1;
      final c = corpCompany(w, 'L', revenue: 0, cash: 1e9);
      for (var i = 0; i < 41; i++) {
        runQuarterEnd(w);
      }
      expect(c.statements.length, 40);
      expect(c.statements.first.label, '1985 Q1');
      expect(c.taxLossCarryforward, closeTo(41 * 312500, 1e-6));
      expect(w.events.where((e) => e.type == 'TAX'), isEmpty);
    });

    test('pays dividends, rates and tests the company in order', () {
      final w = corpWorld()..tick = 60;
      final c = corpCompany(w, 'P', dps: 0.5, cash: 10e6);
      runQuarterEnd(w);
      expect(c.statements.single.dividendsPaid, closeTo(500000, 1e-6));
      expect(c.rating, 'AA'); // debt free
      expect(c.covenantBreaches, 0);
    });
  });

  group('payDividends', () {
    test('no dividend, or not enough cash, pays nothing', () {
      final w = corpWorld();
      final c = corpCompany(w, 'T');
      expect(payDividends(w, c, null), 0);
      c.dividendPerShare = 5; // 5m > 2m cash
      expect(payDividends(w, c, null), 0);
      expect(w.events.last.headline, contains('skips its dividend'));
      expect(w.events.last.severity, 'warn');
    });

    test('withholding, exemptions, shorts and unmodelled holders', () {
      final w = corpWorld();
      final t = corpCompany(w, 'T', cash: 5e6, publicFloat: 500000);
      final hh = corpCompany(
        w,
        'HH',
        jurisdiction: 'HOLDING_HAVEN',
        assets: 0,
        revenue: 0,
      );
      final oc = corpCompany(w, 'OC', assets: 0, revenue: 0);
      giveFloatTo(w, t, playerAcct(w), 0.1);
      w.accounts[hh.accountId]!.positions[t.equityId] = Position(
        qty: 200000,
        avgCost: 1,
        realizedPnl: 0,
      );
      w.accounts[oc.accountId]!.positions[t.equityId] = Position(
        qty: 50000,
        avgCost: 1,
        realizedPnl: 0,
      );
      final sAcc = addEntity(
        w,
        id: 'S',
        kind: 'AGENT',
        name: 'S',
        economyId: 'US',
        cash: 0,
      );
      giveUnits(w, sAcc, t.equityId, -50000);
      final gAcc = addEntity(
        w,
        id: 'G',
        kind: 'AGENT',
        name: 'G',
        economyId: 'US',
        cash: 0,
      );
      giveUnits(w, gAcc, t.equityId, 10000);
      w.entities.remove('ENT:G'); // holder whose entity is unknown
      t.dividendPerShare = 1;
      final st = _stmt();
      final paid = payDividends(w, t, st);
      expect(paid, 1000000);
      expect(st.dividendsPaid, 1000000);
      final me = w.accounts[playerAcct(w)]!;
      expect(me.cash, 10e6 + 85000);
      expect(me.stats.dividendsReceived, 85000);
      expect(me.stats.taxesPaid, 15000);
      // Holding haven: >=10% stake is exempt and not withheld.
      expect(w.accounts[hh.accountId]!.cash, 2e6 + 200000);
      expect(hh.accruals.exemptDividendIncome, 200000);
      expect(hh.accruals.dividendIncome, 0);
      expect(w.accounts[oc.accountId]!.cash, 2e6 + 50000);
      expect(oc.accruals.dividendIncome, 50000);
      expect(oc.accruals.exemptDividendIncome, 0);
      expect(w.accounts[sAcc]!.cash, -50000); // manufactured dividend
      expect(w.accounts[gAcc]!.cash, 10000); // no withholding
      // 14% of the shares sit nowhere: paid straight out of the company.
      expect(w.accounts[t.accountId]!.cash, 5e6 - 1000000);
      expect(w.events.last.headline, contains('pays 1.00/share'));
    });
  });

  test('refreshUnlistedReference prices shells at book per share', () {
    final w = corpWorld();
    final listed = corpCompany(w, 'LST');
    final before = w.instruments[listed.equityId]!.referencePrice;
    refreshUnlistedReference(w, listed);
    expect(w.instruments[listed.equityId]!.referencePrice, before);
    final shell = corpCompany(w, 'SH', assets: 0, revenue: 0, cash: 5e6);
    w.instruments[shell.equityId]!.listed = false;
    refreshUnlistedReference(w, shell);
    expect(w.instruments[shell.equityId]!.referencePrice, 5);
    w.accounts[shell.accountId]!.cash = -1e6;
    refreshUnlistedReference(w, shell);
    expect(w.instruments[shell.equityId]!.referencePrice, 0);
    w.instruments.remove(shell.equityId);
    refreshUnlistedReference(w, shell); // no instrument: no-op
  });

  test('bondCashflows pays coupons, then redeems at maturity', () {
    final w = corpWorld();
    final x = corpCompany(w, 'X', assets: 10e6, cash: 0);
    giveStake(w, x, 0.6);
    final holder = corpCompany(w, 'HC', assets: 0, revenue: 0, cash: 0);
    final id = issueDebt(
      w,
      w.playerEntityId,
      IssueDebtOpts(companyId: x.id, amount: 7e6, form: 'BOND', years: 1),
    );
    final bond = w.instruments[id]! as BondInstrument;
    final sys = w.accounts[w.systemAccountId]!;
    sys.positions[id]!.qty -= 10100;
    giveUnits(w, holder.accountId, id, 10000);
    giveUnits(w, x.accountId, id, 100); // issuer's own paper earns nothing
    // Other bonds are skipped: defaulted, delisted, issuer account missing.
    BondInstrument copy(String cid) => BondInstrument.fromJson(bond.toJson())
      ..id = cid
      ..symbol = cid;
    final dflt = copy('DF')..defaulted = true;
    final gone = copy('GN')..delisted = true;
    final orphan = copy('OR')..issuerAccountId = 'ACC:NOPE';
    final noco = copy('NC')
      ..issuerCompanyId = null
      ..issuerAccountId = w.systemAccountId;
    for (final b in [dflt, gone, orphan, noco]) {
      w.instruments[b.id] = b;
    }
    final sysCash = sys.cash;
    final xCash = w.accounts[x.accountId]!.cash;
    w.accounts[x.accountId]!.cash = 0;
    bondCashflows(w);
    // 100 * 7% / 4 = 1.75 per unit per quarter.
    expect(w.accounts[holder.accountId]!.cash, closeTo(17500, 1e-6));
    expect(holder.accruals.interestIncome, closeTo(17500, 1e-6));
    // Receives 59900 units' coupons, pays the 70000-unit 'NC' bond it issued.
    expect(sys.cash - sysCash, closeTo(59900 * 1.75 - 70000 * 1.75, 1e-6));
    expect(w.accounts[x.accountId]!.cash, closeTo(-122500, 1e-6));
    expect(x.accruals.interestExpense, closeTo(122500, 1e-6));
    expect(bond.delisted, isFalse);
    expect(xCash, greaterThan(0));
    w.tick = bond.maturityTick;
    bondCashflows(w);
    expect(bond.delisted, isTrue);
    expect(bond.unitsOutstanding, 0);
    expect(w.accounts[holder.accountId]!.positions.containsKey(id), isFalse);
    expect(sys.positions.containsKey(id), isFalse);
    // Principal repaid: 101.75 per unit on the 10000 units held.
    expect(
      w.accounts[holder.accountId]!.cash,
      closeTo(17500 + 10000 * 101.75, 1e-6),
    );
  });
}

IncomeStatement _stmt() => IncomeStatement(
  tick: 0,
  label: 'x',
  revenue: 0,
  ebitda: 0,
  depreciation: 0,
  ebit: 0,
  interestExpense: 0,
  interestIncome: 0,
  dividendIncome: 0,
  exemptDividendIncome: 0,
  realizedGains: 0,
  exemptGains: 0,
  otherIncome: 0,
  ebt: 0,
  equityMethodIncome: 0,
  taxableIncome: 0,
  lossCarryforwardUsed: 0,
  tax: 0,
  netIncome: 0,
  taxShield: 0,
  dividendsPaid: 0,
);
