import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const dt = 1 / ticksPerYear;

void main() {
  group('originateLoan', () {
    test('rejects non-positive principal', () {
      final r = instWorld();
      for (final p in [0.0, -5.0, double.nan]) {
        expect(
          () => originateLoan(
            r.w,
            kind: 'COMMERCIAL',
            lenderAccountId: r.b,
            borrowerAccountId: r.a,
            principal: p,
          ),
          throwsCode('BAD_LOAN'),
        );
      }
    });
    test('defaults: variable, 3% spread, 5y, funded', () {
      final r = instWorld();
      final l = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 1000,
      );
      expect(l.rateType, 'VARIABLE');
      expect(l.spread, 0.03);
      expect(l.fixedRate, closeTo(0.07, 1e-15));
      expect(l.economyId, 'US');
      expect(l.seniority, 'SENIOR');
      expect(l.maturityTick, 5 * ticksPerYear);
      expect(l.status, 'ACTIVE');
      expect(r.w.loans[l.id], same(l));
      expect(r.w.accounts[r.b]!.cash, 999000);
      expect(r.w.accounts[r.a]!.cash, 1001000);
      expect(loanRateOf(r.w, l), closeTo(0.07, 1e-15));
    });
    test('explicit terms and unfunded loans', () {
      final r = instWorld();
      final l = originateLoan(
        r.w,
        kind: 'LBO',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 1000,
        rateType: 'FIXED',
        spread: 0.01,
        fixedRate: 0.09,
        years: 2,
        seniority: 'JUNIOR',
        covenants: Covenants(maxDebtToEbitda: 4),
        economyId: 'EU',
        fund: false,
      );
      expect(l.economyId, 'EU');
      expect(l.fixedRate, 0.09);
      expect(l.maturityTick, 2 * ticksPerYear);
      expect(l.covenants.maxDebtToEbitda, 4);
      expect(r.w.accounts[r.b]!.cash, 1000000);
      expect(r.w.accounts[r.a]!.cash, 1000000);
      // fixed loans ignore the base rate; variable ones track it
      expect(loanRateOf(r.w, l), 0.09);
      l.rateType = 'VARIABLE';
      expect(loanRateOf(r.w, l), closeTo(0.02 + 0.01, 1e-15));
    });
  });

  group('repayLoan', () {
    Loan mk(InstWorld r) => originateLoan(
      r.w,
      kind: 'COMMERCIAL',
      lenderAccountId: r.b,
      borrowerAccountId: r.a,
      principal: 1000,
    );
    test('unknown or inactive loans', () {
      final r = instWorld();
      expect(() => repayLoan(r.w, 'nope'), throwsCode('NO_LOAN'));
      final l = mk(r)..status = 'REPAID';
      expect(() => repayLoan(r.w, l.id), throwsCode('NO_LOAN'));
    });
    test('partial repayment keeps the loan active', () {
      final r = instWorld();
      final l = mk(r);
      expect(repayLoan(r.w, l.id, 400), 400);
      expect(l.principal, 600);
      expect(l.status, 'ACTIVE');
      expect(r.w.accounts[r.b]!.cash, 999000 + 400);
    });
    test('full repayment (default amount) closes the loan', () {
      final r = instWorld();
      final l = mk(r);
      expect(repayLoan(r.w, l.id), 1000);
      expect(l.principal, 0);
      expect(l.status, 'REPAID');
    });
    test('payment capped at principal and at borrower cash', () {
      final r = instWorld();
      final l = mk(r);
      expect(repayLoan(r.w, l.id, 5000), 1000);
      final l2 = mk(r);
      r.w.accounts[r.a]!.cash = 250;
      expect(repayLoan(r.w, l2.id), 250);
      expect(l2.principal, 750);
      r.w.accounts[r.a]!.cash = -10;
      expect(repayLoan(r.w, l2.id), 0);
      expect(r.w.accounts[r.a]!.cash, -10);
    });
  });

  group('accrueInterest', () {
    test('positive cash earns base - deposit spread; banks excluded', () {
      final r = instWorld();
      final sys = r.w.accounts[r.w.systemAccountId]!;
      final a = r.w.accounts[r.a]!;
      final acme = r.w.accounts[r.w.companies['ACME']!.accountId]!;
      final bankCash = r.w.accounts[r.bank]!.cash;
      accrueInterest(r.w);
      final i = 1000000 * (0.04 - 0.01) * dt;
      expect(a.cash, closeTo(1000000 + i, 1e-9));
      expect(a.stats.interestEarned, closeTo(i, 1e-12));
      final earned = r.w.accounts.values.fold<double>(
        0,
        (t, x) => t + x.stats.interestEarned,
      );
      expect(sys.cash, closeTo(-earned, 1e-6));
      expect(r.w.accounts[r.bank]!.cash, bankCash);
      final ci = acme.stats.interestEarned;
      expect(ci, closeTo(1000000 * 0.03 * dt, 1e-12));
      expect(
        r.w.companies['ACME']!.accruals.interestIncome,
        closeTo(ci, 1e-12),
      );
    });

    test('overdraft pays base + credit spread to the system', () {
      final r = instWorld();
      final a = r.w.accounts[r.a]!..cash = -1000;
      final sys = r.w.accounts[r.w.systemAccountId]!;
      final sys0 = sys.cash;
      accrueInterest(r.w);
      final i = 1000 * (0.04 + a.margin.creditSpread) * dt;
      expect(a.cash, closeTo(-1000 - i, 1e-12));
      expect(a.stats.interestPaid, closeTo(i, 1e-15));
      expect(sys.cash, isNot(sys0));
    });

    test('overdraft interest goes to an active lender bank', () {
      final r = instWorld();
      final a = r.w.accounts[r.a]!
        ..cash = -1000
        ..margin.lenderBankCompanyId = 'BANK';
      final bank = r.w.companies['BANK']!;
      final bankAcct = r.w.accounts[r.bank]!;
      final b0 = bankAcct.cash;
      accrueInterest(r.w);
      final i = 1000 * (0.04 + a.margin.creditSpread) * dt;
      expect(bankAcct.cash - b0, closeTo(i, 1e-6));
      expect(bank.accruals.interestIncome, closeTo(i, 1e-12));
    });

    test('an inactive lender bank is bypassed; company pays expense', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      final acct = r.w.accounts[acme.accountId]!
        ..cash = -2000
        ..margin.lenderBankCompanyId = 'BANK';
      r.w.companies['BANK']!.status = 'BANKRUPT';
      final b0 = r.w.accounts[r.bank]!.cash;
      accrueInterest(r.w);
      expect(r.w.accounts[r.bank]!.cash, b0);
      expect(r.w.companies['BANK']!.accruals.interestIncome, 0);
      expect(
        acme.accruals.interestExpense,
        closeTo(2000 * (0.04 + acct.margin.creditSpread) * dt, 1e-12),
      );
      // unknown lender id behaves the same
      acct.margin.lenderBankCompanyId = 'GHOST';
      accrueInterest(r.w);
      expect(acct.stats.interestPaid, greaterThan(0));
    });

    test('bankrupt accounts are skipped', () {
      final r = instWorld();
      r.w.accounts[r.a]!.status = 'BANKRUPT';
      accrueInterest(r.w);
      expect(r.w.accounts[r.a]!.cash, 1000000);
    });

    test('short positions pay a borrow fee; futures/delisted exempt', () {
      final r = instWorld();
      addFuture(
        r.w,
        id: 'FUT:Z',
        symbol: 'Z',
        commodityId: 'OIL',
        economyId: 'US',
        expiryTick: 100,
        contractSize: 10,
        price: 5,
      );
      final a = r.w.accounts[r.a]!;
      giveUnits(r.w, r.a, 'EQ:ACME', -100, 10);
      giveUnits(r.w, r.a, 'FUT:Z', -3, 5);
      giveUnits(r.w, r.a, 'FX:EUR', -50, 1.1);
      a.positions['GHOST'] = Position(qty: -4, avgCost: 1, realizedPnl: 0);
      final eq = r.w.instruments['EQ:ACME']!;
      final fxi = r.w.instruments['FX:EUR']!;
      final cash0 = a.cash;
      final sys = r.w.accounts[r.w.systemAccountId]!;
      accrueInterest(r.w);
      final eqRate = 0.04 + eq.borrowSpread + a.margin.borrowSpread;
      final fxRate = 0.02 + fxi.borrowSpread + a.margin.borrowSpread;
      final fee = 100 * 10 * eqRate / 1920 + 50 * 1.1 * fxRate / 1920;
      expect(a.stats.borrowFeesPaid, closeTo(fee, 1e-12));
      final interest = cash0 * 0.03 * dt;
      expect(a.cash, closeTo(cash0 + interest - fee, 1e-9));
      expect(sys.cash, greaterThan(-1e9));
      // delisted instruments are exempt
      eq.delisted = true;
      final paid = a.stats.borrowFeesPaid;
      accrueInterest(r.w);
      expect(
        a.stats.borrowFeesPaid - paid,
        closeTo(50 * 1.1 * fxRate / 1920, 1e-12),
      );
    });

    test('company short seller books borrow fee as interest expense', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      giveUnits(r.w, acme.accountId, 'EQ:ACME', -10, 10);
      accrueInterest(r.w);
      expect(acme.accruals.interestExpense, greaterThan(0));
    });

    test('long foreign currency earns that economy base rate (carry)', () {
      final r = instWorld();
      giveUnits(r.w, r.a, 'FX:EUR', 10000, 1.1);
      final cb = r.w.economies['EU']!.centralBankAccountId;
      r.w.accounts[cb]!.cash = 0;
      giveUnits(r.w, cb, 'FX:EUR', 10000, 1.1);
      final a = r.w.accounts[r.a]!;
      final e0 = a.stats.interestEarned;
      accrueInterest(r.w);
      final cash = 1000000 * 0.03 * dt;
      final carry = 10000 * 1.1 * (0.02 - 0.01) / ticksPerYear;
      expect(a.stats.interestEarned - e0, closeTo(cash + carry, 1e-9));
      expect(r.w.accounts[cb]!.stats.interestEarned, 0);
    });

    test('active loans move interest from borrower to lender', () {
      final r = instWorld();
      final l = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 100000,
        rateType: 'FIXED',
        fixedRate: 0.1,
      );
      final dead = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 1,
      )..status = 'REPAID';
      final orphan = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 1,
      );
      r.w.accounts.remove(r.b);
      final a = r.w.accounts[r.a]!;
      final cash0 = a.cash;
      accrueInterest(r.w);
      expect(l.interestPaid, 0);
      expect(orphan.interestPaid, 0);
      expect(dead.interestPaid, 0);
      expect(a.cash, closeTo(cash0 + cash0 * 0.03 * dt, 1e-9));
    });

    test('loan interest, with company borrower and lender accruals', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      final l = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: acme.accountId,
        borrowerAccountId: r.b,
        principal: 100000,
        rateType: 'FIXED',
        fixedRate: 0.1,
        fund: false,
      );
      final bAcct = r.w.accounts[r.b]!;
      final ie = acme.accruals.interestIncome;
      accrueInterest(r.w);
      final i = 100000 * 0.1 * dt;
      expect(l.interestPaid, closeTo(i, 1e-15));
      expect(bAcct.stats.interestPaid, closeTo(i, 1e-15));
      // ACME also earned deposit interest on its own cash
      expect(
        acme.accruals.interestIncome - ie,
        closeTo(i + 1000000 * 0.03 * dt, 1e-9),
      );
      // lender entity is a company, borrower is not
      final bk = originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.a,
        borrowerAccountId: acme.accountId,
        principal: 50000,
        rateType: 'FIXED',
        fixedRate: 0.1,
        fund: false,
      );
      final ex = acme.accruals.interestExpense;
      accrueInterest(r.w);
      expect(
        acme.accruals.interestExpense - ex,
        closeTo(50000 * 0.1 * dt, 1e-12),
      );
      expect(bk.interestPaid, closeTo(50000 * 0.1 * dt, 1e-12));
    });
  });

  group('call loans and bank funding', () {
    test('syncCallLoans funds overdrafts from the lender bank cash', () {
      final r = instWorld();
      final bank = r.w.companies['BANK']!;
      r.w.accounts[r.a]!
        ..cash = -5000
        ..margin.lenderBankCompanyId = 'BANK';
      r.w.accounts[r.b]!
        ..cash = -1000
        ..margin.lenderBankCompanyId = 'BANK';
      final c0 = r.w.accounts[r.bank]!.cash;
      syncCallLoans(r.w);
      expect(bank.bank!.callLoansFunded, 6000);
      expect(r.w.accounts[r.bank]!.cash, c0 - 6000);
      r.w.accounts[r.a]!.cash = 100;
      syncCallLoans(r.w);
      expect(bank.bank!.callLoansFunded, 1000);
      expect(r.w.accounts[r.bank]!.cash, c0 - 1000);
    });
    test('syncCallLoans skips inactive banks and non-banks', () {
      final r = instWorld();
      r.w.accounts[r.a]!
        ..cash = -5000
        ..margin.lenderBankCompanyId = 'BANK';
      r.w.companies['BANK']!.status = 'BANKRUPT';
      final c0 = r.w.accounts[r.bank]!.cash;
      syncCallLoans(r.w);
      expect(r.w.accounts[r.bank]!.cash, c0);
      expect(r.w.companies['BANK']!.bank!.callLoansFunded, 0);
    });
    test('accrueBankFunding pays deposit and wholesale interest', () {
      final r = instWorld();
      final bank = r.w.companies['BANK']!;
      bank.bank!.wholesaleFunding = 1000000;
      final acct = r.w.accounts[r.bank]!;
      final c0 = acct.cash;
      final sys = r.w.accounts[r.w.systemAccountId]!;
      final s0 = sys.cash;
      accrueBankFunding(r.w);
      final i =
          (80000000 * (0.04 - bank.bank!.depositSpread) + 1000000 * 0.045) /
          ticksPerYear;
      expect(c0 - acct.cash, closeTo(i, 1e-9));
      expect(sys.cash - s0, closeTo(i, 1e-9));
      expect(bank.accruals.interestExpense, closeTo(i, 1e-9));
      // non-banks and inactive banks are untouched
      bank.status = 'BANKRUPT';
      final c1 = acct.cash;
      accrueBankFunding(r.w);
      expect(acct.cash, c1);
    });
  });
}
