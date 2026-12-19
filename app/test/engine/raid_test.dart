// Port of packages/engine/test/raid.test.ts.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/corporate/ownership.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

({WorldState w, Company target, String player}) raidWorld() {
  final w = emptyWorld(
    scenarioId: 'raid',
    scenarioName: 'raid',
    startYear: 1985,
    seed: 3,
    durationTicks: 240,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(id: 'US', name: 'US', currency: 'USD', isNumeraire: true),
  );
  addCompany(
    w,
    CompanyOpts(
      id: 'BANK',
      name: 'First Bank',
      ticker: 'FB',
      kind: 'BANK',
      economyId: 'US',
      shares: 1000000,
      price: 50,
      cash: 500000000,
      bank: CompanyBankOpts(deposits: 400000000),
    ),
  );
  final target = addCompany(
    w,
    CompanyOpts(
      id: 'TGT',
      name: 'Target Industries',
      ticker: 'TGT',
      economyId: 'US',
      shares: 1000000,
      price: 20,
      cash: 2000000,
      operatingAssets: 25000000,
      revenue: 30000000,
      ebitdaMargin: 0.2,
    ),
  );
  final player = addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'Raider',
    economyId: 'US',
    cash: 10000000,
  );
  return (w: w, target: target, player: player);
}

void main() {
  group('corporate raid: holding haven -> LBO shell -> tender -> merger', () {
    test('pushes LBO debt down onto the target', () {
      final r = raidWorld();
      final w = r.w;
      final target = r.target;
      final me = w.playerEntityId;

      final holdco = incorporate(
        w,
        me,
        IncorporateOpts(
          ownerAccountId: r.player,
          name: 'Raider Holdings',
          ticker: 'RHLD',
          jurisdiction: 'HOLDING_HAVEN',
          kind: 'HOLDING',
          initialCapital: 8000000,
        ),
      );
      expect(controls(w, me, holdco.id), isTrue);

      final shell = incorporate(
        w,
        me,
        IncorporateOpts(
          ownerAccountId: holdco.accountId,
          name: 'Raider Acquisition Corp',
          ticker: 'RACQ',
          jurisdiction: 'ONSHORE_HIGH_TAX',
          kind: 'SHELL',
          initialCapital: 7000000,
        ),
      );
      expect(controls(w, me, shell.id), isTrue);

      final loanId = issueDebt(
        w,
        me,
        IssueDebtOpts(
          companyId: shell.id,
          amount: 30000000,
          form: 'LOAN',
          years: 7,
          kind: 'LBO',
          spread: 0.05,
        ),
      );
      expect(w.loans[loanId]!.borrowerAccountId, shell.accountId);
      expect(w.accounts[shell.accountId]!.cash, greaterThan(30000000));

      final tr = tenderOffer(
        w,
        me,
        bidderAccountId: shell.accountId,
        targetCompanyId: target.id,
        price: 30,
        maxShares: 1000000,
      );
      expect(tr.finalStake, greaterThanOrEqualTo(0.5));
      expect(tr.controlAchieved, isTrue);
      expect(controls(w, me, target.id), isTrue);

      final cashBefore = w.accounts[target.accountId]!.cash;
      final m = leveragedMerger(w, me, shell.id, target.id);
      expect(m.debtTransferred, closeTo(30000000, 0.5));
      expect(w.loans[loanId]!.borrowerAccountId, target.accountId);
      expect(w.companies[shell.id]!.status, 'MERGED');
      expect(
        w.accounts[target.accountId]!.cash,
        closeTo(cashBefore + m.cashTransferred, 5e-7),
      );
      // Target shares flow up to the holding company, which the player
      // still controls.
      final holdAcct = w.accounts[holdco.accountId]!;
      expect(
        holdAcct.positions[target.equityId]!.qty,
        closeTo(m.sharesDistributed, 5e-7),
      );
      expect(
        stakeFraction(w, holdAcct.ownerId, target.id),
        greaterThanOrEqualTo(0.5),
      );
      expect(controls(w, me, target.id), isTrue);
    });

    test('refuses a merger without a majority stake', () {
      final r = raidWorld();
      final w = r.w;
      final me = w.playerEntityId;
      final shell = incorporate(
        w,
        me,
        IncorporateOpts(
          ownerAccountId: r.player,
          name: 'Small Shell',
          ticker: 'SML',
          jurisdiction: 'ONSHORE_HIGH_TAX',
          initialCapital: 1000000,
        ),
      );
      expect(
        () => leveragedMerger(w, me, shell.id, r.target.id),
        throwsA(isA<EngineError>()),
      );
    });
  });
}
