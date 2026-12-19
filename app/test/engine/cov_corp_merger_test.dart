import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

void main() {
  // The player owns shell S (1m shares); S owns 60% of target T.
  ({WorldState w, Company s, Company t}) setup() {
    final w = corpWorld();
    final t = corpCompany(w, 'T');
    final s = incorporate(
      w,
      w.playerEntityId,
      IncorporateOpts(
        ownerAccountId: playerAcct(w),
        name: 'Shell',
        ticker: 'SHL',
        jurisdiction: 'ONSHORE_HIGH_TAX',
        initialCapital: 4e6,
      ),
    );
    giveFloatTo(w, t, s.accountId, 0.6);
    return (w: w, s: s, t: t);
  }

  test('guards: same company, no majority, no control', () {
    final r = setup();
    final me = r.w.playerEntityId;
    expectCode(() => leveragedMerger(r.w, me, r.s.id, r.s.id), 'SAME');
    final y = corpCompany(r.w, 'Y');
    giveStake(r.w, y, 0.6);
    expectCode(() => leveragedMerger(r.w, me, r.s.id, y.id), 'NEED_MAJORITY');
    r.w.accounts[r.s.accountId]!.positions.remove(r.t.equityId);
    expectCode(() => leveragedMerger(r.w, me, r.s.id, r.t.id), 'NO_CONTROL');
  });

  test('merger moves debt, cash, holdings and shareholders', () {
    final r = setup();
    final w = r.w;
    final me = w.playerEntityId;
    final sAcct = w.accounts[r.s.accountId]!;
    final tAcct = w.accounts[r.t.accountId]!;
    // Second shell owner who already holds some target shares.
    final x = addEntity(
      w,
      id: 'X',
      kind: 'FUND',
      name: 'X',
      economyId: 'US',
      cash: 0,
    );
    w.accounts[playerAcct(w)]!.positions[r.s.equityId]!.qty -= 200000;
    w.accounts[x]!.positions[r.s.equityId] = Position(
      qty: 200000,
      avgCost: 1,
      realizedPnl: 0,
    );
    giveFloatTo(w, r.t, x, 0.1);
    // Debt: an active loan, a repaid one, and a bond issued by the shell.
    final loan = issueDebt(
      w,
      me,
      IssueDebtOpts(companyId: r.s.id, amount: 1e6, form: 'LOAN', years: 3),
    );
    final repaid = corpLoan(w, r.s, 5e6)..status = 'REPAID';
    final bid = issueDebt(
      w,
      me,
      IssueDebtOpts(companyId: r.s.id, amount: 2e6, form: 'BOND', years: 3),
    );
    // Other shell holdings merge into the target's.
    final y = corpCompany(w, 'Y');
    giveFloatTo(w, y, r.s.accountId, 0.001);
    giveFloatTo(w, y, r.t.accountId, 0.002);
    final z = corpCompany(w, 'Z');
    giveFloatTo(w, z, r.s.accountId, 0.003);
    r.s.taxLossCarryforward = 7;
    r.t.taxLossCarryforward = 3;
    final cash = sAcct.cash;
    final tCash = tAcct.cash;
    final res = leveragedMerger(w, me, r.s.id, r.t.id);
    expect(res.debtTransferred, 3e6);
    expect(res.cashTransferred, cash);
    expect(res.sharesDistributed, 600000);
    expect(tAcct.cash, tCash + cash);
    expect(sAcct.cash, 0);
    expect(w.loans[loan]!.borrowerAccountId, r.t.accountId);
    expect(repaid.borrowerAccountId, r.s.accountId);
    final bond = w.instruments[bid]! as BondInstrument;
    expect(bond.issuerAccountId, r.t.accountId);
    expect(bond.issuerCompanyId, r.t.id);
    // 80% of the target stake to the player, 20% to X (on top of its 10%).
    expect(
      w.accounts[playerAcct(w)]!.positions[r.t.equityId]!.qty,
      closeTo(480000, 1e-6),
    );
    expect(w.accounts[x]!.positions[r.t.equityId]!.qty, closeTo(220000, 1e-6));
    expect(
      w.accounts[x]!.positions[r.t.equityId]!.avgCost,
      closeTo((20 * 100000 + 20 * 120000) / 220000, 1e-9),
    );
    expect(
      w.accounts[playerAcct(w)]!.positions.containsKey(r.s.equityId),
      isFalse,
    );
    expect(sAcct.positions, isEmpty);
    expect(tAcct.positions[y.equityId]!.qty, 3000);
    expect(tAcct.positions[z.equityId]!.qty, 3000);
    expect(r.t.taxLossCarryforward, 10);
    expect(r.s.status, 'MERGED');
    expect(sAcct.status, 'BANKRUPT');
    expect(w.instruments[r.s.equityId]!.delisted, isTrue);
    expect(w.events.last.type, 'MERGER');
    expect(w.events.last.headline, contains('3000000 of LBO debt'));
  });
}
