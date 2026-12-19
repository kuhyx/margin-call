import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/corporate/bankruptcy.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

Loan loan(
  WorldState w,
  Company borrower,
  double principal,
  String seniority, {
  String? lender,
}) {
  final l = corpLoan(w, borrower, principal, lender: lender)
    ..seniority = seniority;
  return l;
}

void main() {
  test('inactive companies are ignored', () {
    final w = corpWorld();
    final c = corpCompany(w, 'X')..status = 'MERGED';
    declareBankruptcy(w, c, 'again');
    expect(c.status, 'MERGED');
    expect(w.counters.bankruptcies, 0);
  });

  test('absolute priority: secured, senior, then subordinated', () {
    final w = corpWorld();
    final x = corpCompany(w, 'X', assets: 10e6, cash: 0); // estate 3.5m
    final sec = loan(w, x, 2e6, 'SECURED');
    final sen = loan(w, x, 3e6, 'SENIOR');
    final sub = loan(w, x, 5e6, 'SUBORDINATED');
    final sys = w.accounts[w.systemAccountId]!;
    final cash0 = sys.cash;
    final pub = w.accounts[x.publicFloatAccountId]!;
    final pubCash = pub.cash;
    declareBankruptcy(w, x, 'test');
    // secured paid in full, senior 50%, sub nothing.
    expect(sys.cash - cash0, closeTo(2e6 + 1.5e6, 1e-6));
    for (final l in [sec, sen, sub]) {
      expect(l.status, 'DEFAULTED');
      expect(l.principal, 0);
    }
    expect(x.status, 'BANKRUPT');
    expect(x.rating, 'D');
    expect(x.operatingAssets, 0);
    expect(w.accounts[x.accountId]!.status, 'BANKRUPT');
    expect(w.accounts[x.accountId]!.cash, 0);
    expect(w.counters.bankruptcies, 1);
    expect(pub.cash, pubCash); // no residual for equity
    expect(pub.positions.containsKey(x.equityId), isFalse);
    final eq = w.instruments[x.equityId]!;
    expect(eq.delisted, isTrue);
    expect(eq.halted, isTrue);
    final ev = w.events.lastWhere((e) => e.type == 'BANKRUPTCY');
    expect(ev.headline, contains('Senior recovery 50%'));
    expect(ev.severity, 'critical');
    expect(w.economies['US']!.creditImpulse, closeTo(-0.01, 1e-12));
  });

  test('bank lender books losses; loans lent by the estate are sold', () {
    final w = corpWorld();
    final bank = corpCompany(
      w,
      'BK',
      kind: 'BANK',
      cash: 100e6,
      assets: 0,
      revenue: 0,
      bank: CompanyBankOpts(deposits: 50e6),
    );
    final y = corpCompany(w, 'Y');
    final x = corpCompany(w, 'X', assets: 10e6, cash: 0);
    final owed = loan(w, x, 4e6, 'SENIOR', lender: bank.accountId);
    final lent = loan(w, y, 1e6, 'SENIOR', lender: x.accountId);
    declareBankruptcy(w, x, 'test');
    // estate = 3.5m + 0.6m for the loan it made = 4.1m >= 4m: full recovery.
    expect(owed.status, 'DEFAULTED');
    expect(bank.bank!.loanLosses, 0);
    expect(lent.lenderAccountId, w.systemAccountId);
    expect(lent.status, 'ACTIVE');
    expect(w.accounts[bank.accountId]!.cash, closeTo(104e6, 1e-6));
    // A second failure with less estate: the bank takes a loss.
    final z = corpCompany(w, 'Z', assets: 10e6, cash: 0);
    final owed2 = loan(w, z, 7e6, 'SENIOR', lender: bank.accountId);
    declareBankruptcy(w, z, 'test');
    expect(owed2.status, 'DEFAULTED');
    expect(bank.bank!.loanLosses, closeTo(3.5e6, 1e-6));
  });

  test('estate liquidates positions, shorts and property', () {
    final w = corpWorld();
    final y = corpCompany(w, 'Y');
    final z = corpCompany(w, 'Z');
    final u = corpCompany(w, 'U', price: 7);
    w.instruments[u.equityId]!.listed = false;
    final x = corpCompany(w, 'X', assets: 1e6, cash: 1e6);
    final acct = w.accounts[x.accountId]!;
    giveUnits(w, x.accountId, y.equityId, 1000);
    giveUnits(w, x.accountId, z.equityId, -500);
    giveUnits(w, x.accountId, u.equityId, 100);
    acct.positions['GHOST'] = Position(qty: 5, avgCost: 1, realizedPnl: 0);
    giveUnits(w, x.accountId, corpCompany(w, 'W').equityId, 0);
    acct.properties['US'] = 4;
    w.propertyMarkets['US'] = PropertyMarket(
      economyId: 'US',
      priceIndex: 250,
      initialPriceIndex: 100,
      rentalYield: 0.04,
      momentum: 0,
      foreclosureOverhang: 0,
      transactionCost: 0.02,
    );
    acct.properties['EU'] = 2; // no market: worth nothing
    expect(w.instruments[z.equityId]!.shortInterest, 500);
    final expected =
        1e6 +
        1000 * markPrice(w, y.equityId) * 0.7 +
        -500 * markPrice(w, z.equityId) * 1.1 +
        100 * 7 * 0.7 +
        4 * 250 * 0.6 +
        1e6 * 0.35;
    loan(w, x, 1e12, 'SENIOR');
    final sys = w.accounts[w.systemAccountId]!;
    final cash0 = sys.cash;
    declareBankruptcy(w, x, 'test');
    expect(sys.cash - cash0, closeTo(expected, 1e-6));
    // Unknown instruments and zero-qty positions are left untouched.
    expect(acct.positions.keys, unorderedEquals(['GHOST', 'EQ:W']));
    expect(acct.properties, isEmpty);
    expect(sys.positions[y.equityId]!.qty, 1000);
    expect(sys.positions[z.equityId]!.qty, -500);
    expect(w.instruments[z.equityId]!.shortInterest, 0);
  });

  test('bank failure: call loans recovered, deposits are senior claims', () {
    final w = corpWorld();
    final bank = corpCompany(
      w,
      'BK',
      kind: 'BANK',
      cash: 50e6,
      assets: 0,
      revenue: 0,
      bank: CompanyBankOpts(deposits: 90e6, wholesaleFunding: 10e6),
    );
    bank.bank!.callLoansFunded = 5e6;
    final client = w.accounts[playerAcct(w)]!
      ..cash = -5e6
      ..margin.lenderBankCompanyId = bank.id;
    declareBankruptcy(w, bank, 'run');
    expect(client.margin.lenderBankCompanyId, isNull);
    expect(bank.bank!.callLoansFunded, 0);
    expect(bank.bank!.deposits, 0);
    expect(bank.bank!.wholesaleFunding, 0);
    final ev = w.events.lastWhere((e) => e.type == 'BANKRUPTCY');
    // estate 50m + 80% of 5m = 54m against 100m of deposits.
    expect(ev.headline, contains('Senior recovery 54%'));
    expect(w.economies['US']!.creditImpulse, closeTo(-0.06, 1e-12));
  });

  test('a solvent estate pays equity holders; no claims means 100%', () {
    final w = corpWorld();
    final x = corpCompany(w, 'X', cash: 1e6, assets: 0, revenue: 0);
    final pub = w.accounts[x.publicFloatAccountId]!;
    final before = pub.cash;
    declareBankruptcy(w, x, 'voluntary');
    expect(pub.cash - before, closeTo(1e6, 1e-6));
    final ev = w.events.lastWhere((e) => e.type == 'BANKRUPTCY');
    expect(ev.headline, contains('Senior recovery 100%'));
    // Empty estate and no claims: 0%.
    final e = corpCompany(w, 'E', cash: 0, assets: 0, revenue: 0);
    declareBankruptcy(w, e, 'empty');
    expect(
      w.events.lastWhere((e) => e.type == 'BANKRUPTCY').headline,
      contains('Senior recovery 0%'),
    );
  });

  test('bonds default with recovery paid to holders and book wiped', () {
    final w = corpWorld();
    final x = corpCompany(w, 'X', assets: 10e6, cash: 0);
    giveStake(w, x, 0.6);
    final me = w.playerEntityId;
    final id = issueDebt(
      w,
      me,
      IssueDebtOpts(
        companyId: x.id,
        amount: 7e6,
        form: 'BOND',
        years: 5,
        seniority: 'SUBORDINATED',
      ),
    );
    final bond = w.instruments[id]! as BondInstrument;
    w.accounts[w.systemAccountId]!.cash = 0;
    giveUnits(w, playerAcct(w), id, -100);
    expect(bond.unitsOutstanding, 70000);
    // Only subordinated claim: estate (cash 7m + 3.5m) covers 7m in full.
    final meCash = w.accounts[playerAcct(w)]!.cash;
    declareBankruptcy(w, x, 'test');
    expect(bond.defaulted, isTrue);
    expect(bond.delisted, isTrue);
    expect(bond.rating, 'D');
    expect(bond.recoveryRate, 1);
    expect(bond.shortInterest, 0);
    expect(w.books[id]!.bids, isEmpty);
    expect(w.books[id]!.asks, isEmpty);
    expect(w.accounts[w.systemAccountId]!.positions.containsKey(id), isFalse);
    // Short pays 100 units at par; 60% of the 3.5m residual goes to equity.
    expect(
      w.accounts[playerAcct(w)]!.cash,
      closeTo(meCash - 100 * 100 + 0.6 * 3.5e6, 1e-6),
    );
    expect(w.accounts[w.systemAccountId]!.cash, closeTo(7e6, 1e-6));
  });
}
