import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

void main() {
  // EBITDA of corpCompany is 6m (30m revenue at 20%).
  Loan covLoan(WorldState w, Company c, double principal, Covenants cov) {
    final l = corpLoan(w, c, principal, fixedRate: 0.1);
    l.covenants = cov;
    return l;
  }

  group('testCovenants', () {
    test('no breach resets the counter', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 1e9)..covenantBreaches = 3;
      covLoan(
        w,
        c,
        12e6,
        Covenants(maxDebtToEbitda: 4, minInterestCoverage: 3),
      );
      testCovenants(w, c);
      expect(c.covenantBreaches, 0);
      expect(w.events.where((e) => e.type == 'COVENANT_BREACH'), isEmpty);
    });

    test('leverage breach reprices every loan, then accelerates', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 1e9, cash: 1e6);
      final tight = covLoan(w, c, 30e6, Covenants(maxDebtToEbitda: 4));
      final other = corpLoan(w, c, 1e6);
      final done = covLoan(w, c, 1e6, Covenants(maxDebtToEbitda: 0))
        ..status = 'REPAID';
      testCovenants(w, c);
      expect(c.covenantBreaches, 1);
      expect(tight.spread, closeTo(0.04, 1e-12));
      expect(other.spread, closeTo(0.04, 1e-12));
      expect(done.spread, closeTo(0.02, 1e-12));
      expect(w.events.last.headline, endsWith('(1 consecutive quarter)'));
      expect(w.events.last.severity, 'warn');
      expect(c.status, 'ACTIVE');
      testCovenants(w, c); // second quarter: cash 1m < 31m due
      expect(c.covenantBreaches, 2);
      expect(c.status, 'BANKRUPT');
      expect(
        w.events.firstWhere((e) => e.headline.contains('2 consecutive')),
        isNotNull,
      );
      expect(
        w.events.last.headline,
        contains('files for bankruptcy (covenant acceleration)'),
      );
    });

    test('a borrower that can repay survives acceleration', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 1e9, cash: 100e6);
      covLoan(w, c, 30e6, Covenants(maxDebtToEbitda: 4));
      testCovenants(w, c);
      testCovenants(w, c);
      expect(c.covenantBreaches, 2);
      expect(c.status, 'ACTIVE');
    });

    test('zero EBITDA breaches a leverage test', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 1e9, revenue: 0, cash: 100e6);
      covLoan(w, c, 1e6, Covenants(maxDebtToEbitda: 4));
      testCovenants(w, c);
      expect(c.covenantBreaches, 1);
    });

    test('interest coverage covenant on a bond', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 1e9, cash: 100e6);
      giveStake(w, c, 0.6);
      final id = issueDebt(
        w,
        w.playerEntityId,
        IssueDebtOpts(
          companyId: c.id,
          amount: 30e6,
          form: 'BOND',
          years: 5,
          couponRate: 0.2,
        ),
      );
      final bond = w.instruments[id]! as BondInstrument;
      bond.covenants = Covenants(minInterestCoverage: 2);
      testCovenants(w, c); // EBITDA 6m / interest 6m = 1 < 2
      expect(c.covenantBreaches, 1);
      bond.covenants = Covenants(minInterestCoverage: 0.5);
      testCovenants(w, c);
      expect(c.covenantBreaches, 0);
      bond.covenants = Covenants(minInterestCoverage: 2);
      bond.defaulted = true; // defaulted bonds are not tested
      testCovenants(w, c);
      expect(c.covenantBreaches, 0);
    });

    test('bank deposits do not count towards leverage', () {
      final w = corpWorld();
      final b = corpCompany(
        w,
        'BK',
        kind: 'BANK',
        cash: 100e6,
        assets: 0,
        revenue: 0,
        bank: CompanyBankOpts(deposits: 90e6, wholesaleFunding: 5e6),
      );
      testCovenants(w, b);
      expect(b.covenantBreaches, 0);
    });
  });

  group('testSolvency', () {
    void expectFailure(WorldState w, Company c, String reason) {
      testSolvency(w, c);
      expect(c.status, 'BANKRUPT');
      expect(w.events.last.headline, contains('($reason)'));
    }

    test('healthy and inactive companies are left alone', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A');
      testSolvency(w, c);
      expect(c.status, 'ACTIVE');
      c.status = 'MERGED';
      w.accounts[c.accountId]!.cash = -1e12;
      testSolvency(w, c);
      expect(c.status, 'MERGED');
    });

    test('negative cash and book is insolvency', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 0, cash: -10);
      expectFailure(w, c, 'insolvency');
    });

    test('deeply negative cash with positive book misses payments', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', assets: 10e6, cash: -3e6);
      testSolvency(
        w,
        c,
      ); // Threshold is max(1, 25% of 10m) = 2.5m: -3m is past it, -2m is not.
      expect(c.status, 'BANKRUPT');
      final d = corpCompany(w, 'D', assets: 10e6, cash: -2e6);
      testSolvency(w, d);
      expect(d.status, 'ACTIVE');
    });

    test('banks fail on negative capital or a liquidity hole', () {
      final w = corpWorld();
      CompanyBankOpts opts() => CompanyBankOpts(deposits: 100e6);
      final ok = corpCompany(w, 'OK', kind: 'BANK', cash: 120e6, bank: opts());
      testSolvency(w, ok);
      expect(ok.status, 'ACTIVE');
      final neg = corpCompany(w, 'NEG', kind: 'BANK', cash: 90e6, bank: opts());
      neg.operatingAssets = 0;
      expectFailure(w, neg, 'negative capital');
      final liq = corpCompany(w, 'LQ', kind: 'BANK', cash: 0, bank: opts());
      liq.operatingAssets = 500e6;
      w.accounts[liq.accountId]!.cash = -3e6; // below -2% of 100m
      expectFailure(w, liq, 'liquidity failure');
    });
  });
}
