import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/corporate/actions_part2.dart' as p2;
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

IncorporateOpts inc(
  String owner, {
  String j = 'ONSHORE_HIGH_TAX',
  double cap = 1e6,
  String t = 'NEW',
}) => IncorporateOpts(
  ownerAccountId: owner,
  name: 'New Co',
  ticker: t,
  jurisdiction: j,
  initialCapital: cap,
);

void main() {
  test('incorporate guards and offshore transfer tax', () {
    final w = corpWorld();
    final me = w.playerEntityId;
    final other = corpCompany(w, 'O');
    expectCode(
      () => incorporate(w, me, inc(other.accountId)),
      'NOT_YOUR_ACCOUNT',
    );
    expectCode(
      () => incorporate(w, me, inc(playerAcct(w), cap: 99e6)),
      'NO_CASH',
    );
    final sys = w.accounts[w.systemAccountId]!;
    final sys0 = sys.cash;
    final c = incorporate(w, me, inc(playerAcct(w), j: 'OFFSHORE_HAVEN'));
    expect(c.kind, 'SHELL');
    expect(c.createdByPlayer, isTrue);
    expect(w.accounts[c.accountId]!.cash, 750000);
    expect(sys.cash - sys0, 250000);
    expect(w.accounts[playerAcct(w)]!.cash, 9e6);
    expect(w.instruments[c.equityId]!.referencePrice, 0.75);
    expect(w.events.last.headline, contains('(transfer tax 25%)'));
    expectCode(() => incorporate(w, me, inc(playerAcct(w))), 'DUP_TICKER');
  });

  test('incorporate from a controlled company account', () {
    final w = corpWorld();
    final o = corpCompany(w, 'O');
    giveStake(w, o, 0.6);
    final c = incorporate(
      w,
      w.playerEntityId,
      IncorporateOpts(
        ownerAccountId: o.accountId,
        name: 'S',
        ticker: 'SS',
        jurisdiction: 'HOLDING_HAVEN',
        initialCapital: 1e6,
        kind: 'HOLDING',
        shares: 500,
        economyId: 'US',
      ),
    );
    expect(c.sharesOutstanding, 500);
    expect(c.createdByPlayer, isTrue);
    expect(w.accounts[o.accountId]!.positions[c.equityId]!.qty, 500);
    expect(w.events.last.headline, isNot(contains('transfer tax')));
    // A stranger's account whose entity vanished is refused.
    w.entities.remove('ENT:O');
    expectCode(
      () => incorporate(w, w.playerEntityId, inc(o.accountId, t: 'ZZ')),
      'NOT_YOUR_ACCOUNT',
    );
  });

  test('requireControl and setDividend', () {
    final w = corpWorld();
    final me = w.playerEntityId;
    final c = corpCompany(w, 'A', cash: 5e6);
    expectCode(() => setDividend(w, me, c.id, 1), 'NO_CONTROL');
    giveStake(w, c, 0.6);
    expectCode(() => setDividend(w, me, c.id, -1), 'BAD_DPS');
    expect(setDividend(w, me, c.id, 0.25), 0);
    expect(c.dividendPerShare, 0.25);
    expect(w.events.last.headline, contains('quarterly dividend to 0.25'));
    final paid = setDividend(w, me, c.id, 1, true);
    expect(paid, 1e6);
    expect(c.dividendPerShare, 0.25); // restored
    expect(c.accruals.dividendsPaid, 1e6);
    c.status = 'BANKRUPT';
    expectCode(() => setDividend(w, me, c.id, 1), 'INACTIVE');
  });

  test('issueDebt: loans pick a bank lender, bonds are listed', () {
    final w = corpWorld();
    final me = w.playerEntityId;
    final c = corpCompany(w, 'A');
    giveStake(w, c, 0.6);
    final id = issueDebt(
      w,
      me,
      IssueDebtOpts(
        companyId: c.id,
        amount: 1e6,
        form: 'LOAN',
        years: 3,
        maxDebtToEbitda: 5,
      ),
    );
    expect(w.loans[id]!.lenderAccountId, w.systemAccountId);
    expect(w.loans[id]!.covenants.maxDebtToEbitda, 5);
    final bank = corpCompany(
      w,
      'BK',
      kind: 'BANK',
      bank: CompanyBankOpts(deposits: 1e6),
    );
    final id2 = issueDebt(
      w,
      me,
      IssueDebtOpts(companyId: c.id, amount: 1e6, form: 'LOAN', years: 3),
    );
    expect(w.loans[id2]!.lenderAccountId, bank.accountId);
    final bid = issueDebt(
      w,
      me,
      IssueDebtOpts(companyId: c.id, amount: 1e6, form: 'BOND', years: 2),
    );
    final b = w.instruments[bid]! as BondInstrument;
    expect(b.unitsOutstanding, 10000);
    expect(b.couponRate, 0.07);
    expect(b.symbol, 'A 7.00% 1987');
    expect(w.books.containsKey(bid), isTrue);
    expect(w.accounts[c.accountId]!.cash, 2e6 + 3e6);
  });

  test('stripAssets sells at a haircut and clamps the fraction', () {
    final w = corpWorld();
    final me = w.playerEntityId;
    final c = corpCompany(w, 'A');
    giveStake(w, c, 0.6);
    final cash0 = w.accounts[c.accountId]!.cash;
    final proceeds = stripAssets(w, me, c.id, 0.5);
    expect(proceeds, 10e6);
    expect(c.operatingAssets, 12.5e6);
    expect(c.revenueRunRate, 15e6);
    expect(c.accruals.otherIncome, -2.5e6);
    expect(w.accounts[c.accountId]!.cash, cash0 + 10e6);
    expect(stripAssets(w, me, c.id, 5, 0), 12.5e6);
    expect(c.operatingAssets, 0);
  });

  test('transferCash routes through tax rules', () {
    final w = corpWorld();
    final me = w.playerEntityId;
    final c = corpCompany(w, 'A', cash: 5e6);
    final off = incorporate(w, me, inc(playerAcct(w), j: 'OFFSHORE_HAVEN'));
    giveStake(w, c, 0.6);
    expectCode(
      () => transferCash(w, me, c.accountId, off.accountId, 0),
      'NO_CASH',
    );
    expectCode(
      () => transferCash(w, me, c.accountId, off.accountId, 9e9),
      'NO_CASH',
    );
    final r = transferCash(w, me, c.accountId, off.accountId, 1e6);
    expect(r.tax, 250000);
    expect(r.net, 750000);
    expect(w.accounts[c.accountId]!.stats.taxesPaid, 250000);
    expect(w.events.last.headline, contains('Punitive 25% transfer tax'));
    final n = w.events.length;
    final r2 = transferCash(w, me, c.accountId, playerAcct(w), 1e6);
    expect(r2.tax, 0);
    expect(w.events.length, n);
    expect(
      p2.bookValuePerShare(w, c),
      closeTo(w.accounts[c.accountId]!.cash / 1e6 + 25, 1e-9),
    );
  });
}
