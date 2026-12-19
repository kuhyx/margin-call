// Marks, bond maths, debt/earnings helpers, fair values (market/pricing.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_realestate_test.dart' show addMbs, addPool;
import 'cov_inst_world.dart';

FxSpotInstrument fxSpot(String id) => FxSpotInstrument(
  id: id,
  symbol: id,
  name: id,
  economyId: 'EU',
  tickSize: 0.0001,
  multiplier: 1,
  listed: true,
  shortable: true,
  borrowSpread: 0.01,
  maxShortInterest: 1000,
  shortInterest: 0,
  referencePrice: 1.1,
  halted: false,
  delisted: false,
  baseCurrency: 'EUR',
  baseEconomyId: 'EU',
  pppFairValue: 1.25,
);

PreferredInstrument pref(String id) => PreferredInstrument(
  id: id,
  symbol: id,
  name: id,
  economyId: 'US',
  tickSize: 0.01,
  multiplier: 1,
  listed: true,
  shortable: true,
  borrowSpread: 0.01,
  maxShortInterest: 100,
  shortInterest: 0,
  referencePrice: 20,
  halted: false,
  delisted: false,
  companyId: 'ACME',
  sharesOutstanding: 100,
  par: 25,
  fixedDividend: 2,
  voting: false,
  cumulativeArrears: 0,
);

void main() {
  group('ratings', () {
    test('index, clamped round-trip and investment grade', () {
      expect(ratingIndex('AAA'), 0);
      expect(ratingIndex('D'), 9);
      expect(ratingFromIndex(-3), 'AAA');
      expect(ratingFromIndex(2.6), 'BBB');
      expect(ratingFromIndex(99), 'D');
      expect(isInvestmentGrade('BBB'), isTrue);
      expect(isInvestmentGrade('BB'), isFalse);
    });

    test('ticksToQuarterEnd counts down within the quarter', () {
      expect(ticksToQuarterEnd(0), ticksPerQuarter);
      expect(ticksToQuarterEnd(ticksPerQuarter - 1), 1);
      expect(ticksToQuarterEnd(ticksPerQuarter + 10), ticksPerQuarter - 10);
    });
  });

  group('markPrice', () {
    test('unknown instrument is 0; missing book falls back to reference', () {
      final r = instWorld();
      expect(markPrice(r.w, 'NOPE'), 0);
      r.w.books.remove('EQ:ACME');
      expect(markPrice(r.w, 'EQ:ACME'), 10);
    });

    test('delisted marks: equity, bond, future', () {
      final r = instWorld();
      final eq = r.w.instruments['EQ:ACME']!..delisted = true;
      expect(markPrice(r.w, 'EQ:ACME'), 10);
      r.w.companies['ACME']!.status = 'BANKRUPT';
      expect(markPrice(r.w, 'EQ:ACME'), 0);
      expect(eq.delisted, isTrue);

      final b = addBond(r.w, 'BOND:1', r.a)..delisted = true;
      expect(markPrice(r.w, 'BOND:1'), 100);
      b.defaulted = true;
      expect(markPrice(r.w, 'BOND:1'), 0);

      final f = addFuture(
        r.w,
        id: 'FUT:1',
        symbol: 'F1',
        commodityId: 'OIL',
        economyId: 'US',
        expiryTick: 10,
        contractSize: 1000,
        price: 50,
      )..delisted = true;
      expect(markPrice(r.w, 'FUT:1'), 0);
      f.finalSettlementPrice = 42;
      expect(markPrice(r.w, 'FUT:1'), 42);

      final fx = fxSpot('FX:1')..delisted = true;
      addInstrument(r.w, fx);
      expect(markPrice(r.w, 'FX:1'), 0);
    });
  });

  group('bonds', () {
    test('defaulted or D-rated bonds price at recovery', () {
      final r = instWorld();
      final b = addBond(r.w, 'BOND:1', r.a);
      expect(bondFairPrice(r.w, b, 'D'), 35);
      b.recoveryRate = 0.5;
      expect(bondFairPrice(r.w, b, 'D'), 50);
      b.defaulted = true;
      expect(bondFairPrice(r.w, b), 50);
    });

    test('live bond price falls as rating worsens', () {
      final r = instWorld();
      final b = addBond(r.w, 'BOND:1', r.a);
      final a = bondFairPrice(r.w, b);
      final ccc = bondFairPrice(r.w, b, 'CCC');
      // 5y: ytm = 4% + 1.25% term + 0.9% (A) -> a bit above par for 5% coupon.
      expect(
        a,
        closeTo(bondPriceFromYield(100, 0.05, 5, 0.04 + 0.0125 + 0.009), 1e-9),
      );
      expect(ccc, lessThan(a));
      // Past maturity there is no time left: par.
      r.w.tick = 6 * ticksPerYear;
      expect(bondFairPrice(r.w, b), 100);
    });

    test('price from yield: par at coupon yield, zero periods = face', () {
      expect(bondPriceFromYield(100, 0.04, 5, 0.04), closeTo(100, 1e-6));
      expect(bondPriceFromYield(100, 0.04, 0, 0.2), 100);
      expect(
        bondPriceFromYield(100, 0.04, 5, 0.08),
        lessThan(bondPriceFromYield(100, 0.04, 5, 0.04)),
      );
    });

    test('bondYield inverts the price and caps non-positive prices', () {
      final p = bondPriceFromYield(100, 0.05, 5, 0.07);
      expect(bondYield(100, 0.05, 5, p), closeTo(0.07, 1e-6));
      expect(bondYield(100, 0.05, 5, 0), 9.99);
    });
  });

  group('debt and earnings', () {
    test('annual interest and debt count active loans and live bonds', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      final acct = acme.accountId;
      originateLoan(
        r.w,
        kind: 'TERM',
        lenderAccountId: r.a,
        borrowerAccountId: acct,
        principal: 100000,
        spread: 0.02,
      ); // variable: 4% + 2%
      originateLoan(
        r.w,
        kind: 'TERM',
        lenderAccountId: r.a,
        borrowerAccountId: acct,
        principal: 50000,
        rateType: 'FIXED',
        fixedRate: 0.1,
      );
      final repaid = originateLoan(
        r.w,
        kind: 'TERM',
        lenderAccountId: r.a,
        borrowerAccountId: acct,
        principal: 7777,
      )..status = 'REPAID';
      originateLoan(
        r.w,
        kind: 'TERM',
        lenderAccountId: r.a,
        borrowerAccountId: r.b,
        principal: 999,
      );
      expect(repaid.status, 'REPAID');
      expect(annualInterestBurden(r.w, acct), closeTo(6000 + 5000, 1e-9));
      expect(companyDebt(r.w, acme), 150000);

      addBond(r.w, 'BOND:1', acct); // 1000 units x 100 face x 5%
      expect(annualInterestBurden(r.w, acct), closeTo(11000 + 5000, 1e-9));
      expect(companyDebt(r.w, acme), 250000);
      final dead = addBond(r.w, 'BOND:2', acct)..defaulted = true;
      addBond(r.w, 'BOND:3', acct).delisted = true;
      expect(dead.defaulted, isTrue);
      expect(companyDebt(r.w, acme), 250000);

      final bank = r.w.companies['BANK']!;
      expect(companyDebt(r.w, bank), 80000000);
    });

    test('earnings run rate: high-tax jurisdiction, losses untaxed', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      // revenue 8m x 20% - 5m x 5% = 1.35m, no output gap, 25% tax.
      expect(companyEarningsRunRate(r.w, acme), closeTo(1350000 * 0.75, 1e-6));
      acme.jurisdiction = 'OFFSHORE';
      expect(companyEarningsRunRate(r.w, acme), closeTo(1350000, 1e-6));
      acme.revenueRunRate = 0;
      expect(companyEarningsRunRate(r.w, acme), closeTo(-250000, 1e-6));
    });
  });

  group('equity fair value and book', () {
    test('inactive company is worth nothing; financials use book', () {
      final r = instWorld();
      final bank = r.w.companies['BANK']!;
      final book = companyBookValueFast(r.w, bank);
      expect(book, closeTo(100000000 - 80000000, 1e-6));
      expect(equityFairValue(r.w, bank), closeTo(book / 1000000 * 1.1, 1e-9));
      bank.kind = 'HOLDING';
      expect(equityFairValue(r.w, bank), closeTo(book / 1000000, 1e-9));
      bank.status = 'BANKRUPT';
      expect(equityFairValue(r.w, bank), 0);
    });

    test('operating company capitalizes earnings with a book floor', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      final book = companyBookValueFast(r.w, acme);
      expect(book, 1000000 + 5000000);
      final v = equityFairValue(r.w, acme);
      final rr = 0.04 + r.w.config.equityRiskPremium + 0.009;
      final g = 0.02 < rr - 0.03 ? 0.02 : rr - 0.03;
      final cap = companyEarningsRunRate(r.w, acme) / (rr - g);
      expect(v, closeTo((cap > 0.4 * book ? cap : 0.4 * book) / 1000000, 1e-9));
      expect(fairValue(r.w, r.w.instruments['EQ:ACME']!), v);
    });

    test('a worthless company falls back to a tenth of the reference', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!
        ..operatingAssets = 0
        ..revenueRunRate = 0;
      r.w.accounts[acme.accountId]!.cash = 0;
      expect(equityFairValue(r.w, acme), 1.0);
      r.w.instruments.remove('EQ:ACME');
      expect(equityFairValue(r.w, acme), 0);
    });

    test('book value: unlisted stakes, treasury, loans, bank calls, land', () {
      final r = instWorld();
      final w = r.w;
      final acme = w.companies['ACME']!;
      final acct = w.accounts[acme.accountId]!;
      final base = companyBookValueFast(w, acme);

      acct.positions['EQ:ACME'] = Position(
        qty: 5000,
        avgCost: 10,
        realizedPnl: 0,
      ); // treasury shares are skipped
      acct.positions['GHOST'] = Position(qty: 1, avgCost: 1, realizedPnl: 0);
      expect(companyBookValueFast(w, acme), base);

      final shell = addCompany(
        w,
        CompanyOpts(
          id: 'PRIV',
          name: 'Private',
          ticker: 'PRIV',
          economyId: 'US',
          shares: 100,
          price: 30,
          cash: 0,
          listed: false,
        ),
      );
      expect(w.instruments[shell.equityId]!.delisted, isFalse);
      acct.positions[shell.equityId] = Position(
        qty: 10,
        avgCost: 30,
        realizedPnl: 0,
      );
      expect(companyBookValueFast(w, acme), base + 300);

      originateLoan(
        w,
        kind: 'TERM',
        lenderAccountId: acme.accountId,
        borrowerAccountId: r.a,
        principal: 1000,
        fund: false,
      );
      expect(companyBookValueFast(w, acme), base + 1300);

      acct.properties['US'] = 4;
      expect(companyBookValueFast(w, acme), base + 1300); // no market yet
      w.propertyMarkets['US'] = PropertyMarket(
        economyId: 'US',
        priceIndex: 50,
        initialPriceIndex: 50,
        rentalYield: 0.05,
        momentum: 0,
        foreclosureOverhang: 0,
        transactionCost: 0.02,
      );
      expect(companyBookValueFast(w, acme), base + 1500);

      expect(companyBookValueFast(w, shell), 0);
      expect(bankCallLoans(w, 'BANK'), 0);
      w.accounts[r.b]!
        ..cash = -250
        ..margin.lenderBankCompanyId = 'BANK';
      expect(bankCallLoans(w, 'BANK'), 250);
      expect(
        companyBookValueFast(w, w.companies['BANK']!),
        100000000 + 250 - 80000000,
      );
      w.accounts.remove(acme.accountId);
      expect(companyBookValueFast(w, acme), 0);
    });
  });

  group('fairValue switch', () {
    test('preferred, fx, bond, mbs, etf and future', () {
      final r = instWorld();
      final w = r.w;
      final pf = addInstrument(w, pref('PREF:1'));
      expect(fairValue(w, pf), closeTo(2 / (0.04 + 0.03), 1e-9));
      final fx = addInstrument(w, fxSpot('FX:1'));
      expect(fairValue(w, fx), 1.25);
      final b = addBond(w, 'BOND:1', r.a);
      expect(fairValue(w, b), bondFairPrice(w, b));
      addPool(r);
      final m = addMbs(r, 'MBS:J', 0, 1);
      expect(fairValue(w, m), mbsFairPrice(w, m));
      addEtf(w);
      final etf = w.instruments['ETF:X']! as EtfInstrument;
      expect(fairValue(w, etf), etfNav(w, etf));
      final f = addFuture(
        w,
        id: 'FUT:1',
        symbol: 'F1',
        commodityId: 'NONE',
        economyId: 'US',
        expiryTick: 100,
        contractSize: 10,
        price: 77,
      );
      expect(fairValue(w, f), 77);
      final eqInst = w.instruments['EQ:ACME']! as EquityInstrument;
      w.companies.remove('ACME');
      expect(fairValue(w, eqInst), 10);
    });
  });
}
