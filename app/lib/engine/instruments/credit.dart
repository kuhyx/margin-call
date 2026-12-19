/// Bilateral loans (commercial, LBO, credit lines, mortgages taken by
/// entities) plus per-tick interest transmission:
///   r_loan = r_base + borrower_credit_spread
///   borrow_fee/tick = borrowed_units · spot · (r_base + borrow_spread)
///                     / (240·8)
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/pricing.dart';

Loan originateLoan(
  WorldState w, {
  required String kind,
  required String lenderAccountId,
  required String borrowerAccountId,
  required double principal,
  String? rateType,
  double? spread,
  double? fixedRate,
  double? years,
  String? seniority,
  Covenants? covenants,
  String? economyId,
  bool? fund,
}) {
  if (!(principal > 0)) {
    throw EngineError('BAD_LOAN', 'Principal must be positive');
  }
  final lender = getAccount(w, lenderAccountId);
  final borrower = getAccount(w, borrowerAccountId);
  final econId = economyId ?? borrower.economyId;
  final loan = Loan(
    id: newId(w, 'LN'),
    kind: kind,
    lenderAccountId: lender.id,
    borrowerAccountId: borrower.id,
    principal: principal,
    rateType: rateType ?? 'VARIABLE',
    fixedRate: fixedRate ?? riskFreeRate(w, econId) + (spread ?? 0.03),
    spread: spread ?? 0.03,
    economyId: econId,
    originationTick: w.tick,
    maturityTick: w.tick + jsRound((years ?? 5) * ticksPerYear).toInt(),
    seniority: seniority ?? 'SENIOR',
    covenants: covenants ?? Covenants(),
    status: 'ACTIVE',
    interestPaid: 0,
  );
  w.loans[loan.id] = loan;
  if (fund != false) {
    lender.cash -= loan.principal;
    borrower.cash += loan.principal;
  }
  return loan;
}

double loanRateOf(WorldState w, Loan loan) {
  return loan.rateType == 'VARIABLE'
      ? riskFreeRate(w, loan.economyId) + loan.spread
      : loan.fixedRate;
}

double repayLoan(WorldState w, String loanId, [double? amount]) {
  final loan = w.loans[loanId];
  if (loan == null || loan.status != 'ACTIVE') {
    throw EngineError('NO_LOAN', 'Loan $loanId not active');
  }
  final borrower = getAccount(w, loan.borrowerAccountId);
  final lender = getAccount(w, loan.lenderAccountId);
  final pay = math.min<double>(
    math.min(amount ?? loan.principal, loan.principal),
    math.max(0, borrower.cash),
  );
  borrower.cash -= pay;
  lender.cash += pay;
  loan.principal -= pay;
  if (loan.principal <= 1e-6) {
    loan
      ..principal = 0
      ..status = 'REPAID';
  }
  return pay;
}

/// Interest on cash balances, margin loans, term loans and short borrows —
/// one tick.
void accrueInterest(WorldState w) {
  const dt = 1 / ticksPerYear;
  final sys = getAccount(w, w.systemAccountId);
  for (final a in w.accounts.values) {
    if (a.id == sys.id || a.status == 'BANKRUPT') continue;
    final base = riskFreeRate(w, a.economyId);
    final comp = companyOfAccount(w, a.id);
    if (a.cash > 0) {
      // banks earn via lending, pay deposits separately
      if (comp?.bank != null) continue;
      final i = a.cash * math.max(0, base - w.config.depositSpread) * dt;
      a.cash += i;
      sys.cash -= i;
      a.stats.interestEarned += i;
      if (comp != null) comp.accruals.interestIncome += i;
    } else if (a.cash < 0) {
      final i = -a.cash * (base + a.margin.creditSpread) * dt;
      a.cash -= i;
      final lbId = a.margin.lenderBankCompanyId;
      final lender = lbId != null && lbId.isNotEmpty ? w.companies[lbId] : null;
      final lenderAcct = lender != null && lender.status == 'ACTIVE'
          ? w.accounts[lender.accountId]
          : null;
      (lenderAcct ?? sys).cash += i;
      if (lender?.status == 'ACTIVE') lender!.accruals.interestIncome += i;
      a.stats.interestPaid += i;
      if (comp != null) comp.accruals.interestExpense += i;
    }
    _accrueBorrowFees(w, a, sys);
    _accrueCurrencyCarry(w, a, sys);
  }
  for (final loan in w.loans.values) {
    if (loan.status != 'ACTIVE') continue;
    final borrower = w.accounts[loan.borrowerAccountId];
    final lender = w.accounts[loan.lenderAccountId];
    if (borrower == null || lender == null) continue;
    final i = loan.principal * loanRateOf(w, loan) * dt;
    borrower.cash -= i;
    lender.cash += i;
    loan.interestPaid += i;
    borrower.stats.interestPaid += i;
    lender.stats.interestEarned += i;
    final bc = companyOfAccount(w, borrower.id);
    final lc = companyOfAccount(w, lender.id);
    if (bc != null) bc.accruals.interestExpense += i;
    if (lc != null) lc.accruals.interestIncome += i;
  }
}

void _accrueBorrowFees(WorldState w, Account a, Account sys) {
  for (final MapEntry(key: iid, value: p) in a.positions.entries) {
    if (p.qty >= 0) continue;
    final inst = w.instruments[iid];
    if (inst == null || inst.kind == 'FUTURE' || inst.delisted) continue;
    final rateEcon = inst is FxSpotInstrument
        ? inst.baseEconomyId
        : inst.economyId;
    final r =
        riskFreeRate(w, rateEcon) + inst.borrowSpread + a.margin.borrowSpread;
    final fee =
        (-p.qty * markPrice(w, iid) * inst.multiplier * math.max(0, r)) /
        w.config.borrowFeeDivisor;
    a.cash -= fee;
    sys.cash += fee;
    a.stats.borrowFeesPaid += fee;
    final comp = companyOfAccount(w, a.id);
    if (comp != null) comp.accruals.interestExpense += fee;
  }
}

/// Long foreign-currency balances earn that currency's base rate (the carry
/// trade leg).
void _accrueCurrencyCarry(WorldState w, Account a, Account sys) {
  for (final MapEntry(key: iid, value: p) in a.positions.entries) {
    if (p.qty <= 0) continue;
    final inst = w.instruments[iid];
    if (inst is! FxSpotInstrument) continue;
    final econ = w.economies[inst.baseEconomyId];
    if (econ == null || a.id == econ.centralBankAccountId) continue;
    final i =
        (p.qty *
            markPrice(w, iid) *
            math.max(0, econ.baseRate - w.config.depositSpread)) /
        ticksPerYear;
    a.cash += i;
    sys.cash -= i;
    a.stats.interestEarned += i;
  }
}

/// Banks fund margin loans from their own cash: keep the bank's cash in sync
/// with call-loan balances.
void syncCallLoans(WorldState w) {
  for (final c in w.companies.values) {
    final bank = c.bank;
    if (bank == null || c.status != 'ACTIVE') continue;
    var outstanding = 0.0;
    for (final a in w.accounts.values) {
      if (a.margin.lenderBankCompanyId == c.id && a.cash < 0) {
        outstanding += -a.cash;
      }
    }
    final delta = outstanding - bank.callLoansFunded;
    final acct = w.accounts[c.accountId];
    if (acct != null) acct.cash -= delta;
    bank.callLoansFunded = outstanding;
  }
}

/// Bank pays interest on deposits & wholesale funding (to the outside world).
void accrueBankFunding(WorldState w) {
  final sys = getAccount(w, w.systemAccountId);
  for (final c in w.companies.values) {
    final bank = c.bank;
    if (bank == null || c.status != 'ACTIVE') continue;
    final acct = w.accounts[c.accountId];
    if (acct == null) continue;
    final base = riskFreeRate(w, c.economyId);
    final i =
        (bank.deposits * math.max(0, base - bank.depositSpread) +
            bank.wholesaleFunding * (base + 0.005)) /
        ticksPerYear;
    acct.cash -= i;
    sys.cash += i;
    c.accruals.interestExpense += i;
  }
}
