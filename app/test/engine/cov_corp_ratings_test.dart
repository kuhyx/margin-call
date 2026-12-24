import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/ratings.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

void main() {
  group('modelRating (operating companies)', () {
    test('bankrupt is D, debt-free depends on book value', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A');
      expect(modelRating(w, c), 'AA');
      c.status = 'BANKRUPT';
      expect(modelRating(w, c), 'D');
      c.status = 'ACTIVE';
      c
        ..operatingAssets = 0
        ..revenueRunRate = 0;
      w.accounts[c.accountId]!.cash = -5;
      expect(modelRating(w, c), 'B');
    });

    test('leverage and coverage buckets map to ratings', () {
      final w = corpWorld();
      // EBITDA is 6m; book stays positive. Each row: debt, rate, score.
      final c = corpCompany(w, 'A', assets: 1e9);
      final cases = <(double, double, int)>[
        (3e6, 0.01, 0), // lev .5, cov 200
        (9e6, 0.05, 1), // lev 1.5 (1), cov 13 (0)
        (9e6, 0.07, 2), // cov 9.5 (1)
        (9e6, 0.1, 3), // cov 6.7 (2)
        (15e6, 0.1, 5), // lev 2.5 (2), cov 4 (3)
        (21e6, 0.1, 7), // lev 3.5 (3), cov 2.9 (4)
        (27e6, 0.1, 8), // lev 4.5 (4), cov 2.2 (4)
        (33e6, 0.1, 10), // lev 5.5 (5), cov 1.8 (5)
        (45e6, 0.1, 11), // lev 7.5 (6), cov 1.3 (5)
        (60e6, 0.1, 13), // lev 10 (7), cov 1.0 (6)
        (60e6, 0.2, 14), // cov .5 (7)
      ];
      for (final (debt, rate, score) in cases) {
        w.loans.clear();
        corpLoan(w, c, debt, fixedRate: rate);
        expect(modelRating(w, c), ratingFromIndex(score / 2), reason: '$debt');
      }
    });

    test('zero EBITDA and negative book penalise the score', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', revenue: 0, assets: 0, cash: 0);
      corpLoan(w, c, 10e6, fixedRate: 0);
      // lev 99 -> 7, cov 99 -> 0 (no interest), book < 0 -> +3 => 10/2
      expect(modelRating(w, c), ratingFromIndex(5));
    });
  });

  group('bank ratings', () {
    String rateBank(double deposits) {
      final w = corpWorld();
      final b = corpCompany(
        w,
        'BK',
        kind: 'BANK',
        cash: 100e6,
        assets: 0,
        revenue: 0,
        bank: CompanyBankOpts(deposits: deposits),
      );
      return modelRating(w, b);
    }

    test('capital ratio thresholds', () {
      // book = 100m - deposits; assets = book + deposits = 100m.
      expect(rateBank(80e6), 'AA'); // 20%
      expect(rateBank(90e6), 'A'); // 10%
      expect(rateBank(92e6), 'BBB'); // 8%
      expect(rateBank(95e6), 'BB'); // 5%
      expect(rateBank(97e6), 'B'); // 3%
      expect(rateBank(98.5e6), 'CCC'); // 1.5%
      expect(rateBank(99.5e6), 'CC'); // 0.5%
      expect(rateBank(101e6), 'C'); // negative book
    });

    test('bankCapitalRatio edge cases', () {
      final w = corpWorld();
      final plain = corpCompany(w, 'A');
      expect(bankCapitalRatio(w, plain), 1);
      final b = corpCompany(
        w,
        'BK',
        kind: 'BANK',
        cash: 0,
        assets: 0,
        revenue: 0,
        bank: CompanyBankOpts(deposits: 0),
      );
      expect(bankCapitalRatio(w, b), -1);
      w.accounts.remove(b.accountId);
      expect(bankCapitalRatio(w, b), 1);
    });
  });

  group('rating migration', () {
    test('reviewRating: no change when already at model rating', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', rating: 'AA');
      reviewRating(w, c);
      expect(c.rating, 'AA');
      expect(c.ratingHistory, isEmpty);
    });

    test('downgrades up to three notches, upgrades one notch', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', rating: 'AAA', assets: 1e9);
      corpLoan(w, c, 60e6, fixedRate: 0.2); // model: very weak
      reviewRating(w, c);
      expect(ratingIndex(c.rating), ratingIndex('AAA') + 3);
      expect(c.ratingHistory.last.rating, c.rating);
      expect(w.counters.ratingDowngrades, 1);
      w.loans.clear();
      reviewRating(w, c); // debt free: AA, one notch up from AAA+3
      expect(ratingIndex(c.rating), ratingIndex('AAA') + 2);
    });

    test('setCompanyRating relabels live bonds and logs the event', () {
      final w = corpWorld();
      final c = corpCompany(w, 'A', rating: 'A');
      final b = BondInstrument(
        id: 'B1',
        symbol: 'B1',
        name: 'bond',
        economyId: 'US',
        tickSize: 0.01,
        multiplier: 1,
        listed: false,
        shortable: false,
        borrowSpread: 0,
        maxShortInterest: 0,
        shortInterest: 0,
        referencePrice: 100,
        halted: false,
        delisted: false,
        issuerCompanyId: c.id,
        issuerAccountId: c.accountId,
        face: 100,
        couponRate: 0.05,
        issueTick: 0,
        maturityTick: 100,
        unitsOutstanding: 10,
        seniority: 'SENIOR',
        covenants: Covenants(),
        rating: 'A',
        defaulted: false,
      );
      final dead = BondInstrument.fromJson(b.toJson())
        ..defaulted = true
        ..id = 'B2';
      w.instruments['B1'] = b;
      w.instruments['B2'] = dead;
      final n = w.events.length;
      setCompanyRating(w, c, 'A'); // no-op
      expect(w.events.length, n);
      setCompanyRating(w, c, 'AA');
      expect(b.rating, 'AA');
      expect(dead.rating, 'A');
      expect(w.events.last.type, 'RATING_CHANGE');
      expect(w.events.last.headline, contains('upgraded'));
      expect(w.counters.ratingDowngrades, 0);
    });
  });

  test('annualEbitdaEstimate scales with the output gap', () {
    final w = corpWorld();
    final c = corpCompany(w, 'A');
    expect(annualEbitdaEstimate(w, c), 6e6);
    w.economies['US']!.outputGap = -0.1;
    expect(annualEbitdaEstimate(w, c), closeTo(5.4e6, 1e-6));
    w.economies.clear();
    expect(annualEbitdaEstimate(w, c), 6e6);
  });
}
