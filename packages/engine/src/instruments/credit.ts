/**
 * Bilateral loans (commercial, LBO, credit lines, mortgages taken by entities)
 * plus per-tick interest transmission:
 *   r_loan = r_base + borrower_credit_spread
 *   borrow_fee/tick = borrowed_units · spot · (r_base + borrow_spread) / (240·8)
 */
import { TICKS_PER_YEAR } from '../core/clock';
import type { Account, Covenants, Id, Loan, LoanKind, Seniority, WorldState } from '../core/types';
import { EngineError, companyOfAccount, getAccount, newId } from '../core/world';
import { markPrice, riskFreeRate } from '../market/pricing';

export function originateLoan(
  w: WorldState,
  opts: {
    kind: LoanKind;
    lenderAccountId: Id;
    borrowerAccountId: Id;
    principal: number;
    rateType?: 'FIXED' | 'VARIABLE';
    spread?: number;
    fixedRate?: number;
    years?: number;
    seniority?: Seniority;
    covenants?: Covenants;
    economyId?: Id;
    fund?: boolean;
  },
): Loan {
  if (!(opts.principal > 0)) throw new EngineError('BAD_LOAN', 'Principal must be positive');
  const lender = getAccount(w, opts.lenderAccountId);
  const borrower = getAccount(w, opts.borrowerAccountId);
  const economyId = opts.economyId ?? borrower.economyId;
  const loan: Loan = {
    id: newId(w, 'LN'),
    kind: opts.kind,
    lenderAccountId: lender.id,
    borrowerAccountId: borrower.id,
    principal: opts.principal,
    rateType: opts.rateType ?? 'VARIABLE',
    fixedRate: opts.fixedRate ?? riskFreeRate(w, economyId) + (opts.spread ?? 0.03),
    spread: opts.spread ?? 0.03,
    economyId,
    originationTick: w.tick,
    maturityTick: w.tick + Math.round((opts.years ?? 5) * TICKS_PER_YEAR),
    seniority: opts.seniority ?? 'SENIOR',
    covenants: opts.covenants ?? { maxDebtToEbitda: null, minInterestCoverage: null },
    status: 'ACTIVE',
    interestPaid: 0,
  };
  w.loans[loan.id] = loan;
  if (opts.fund !== false) {
    lender.cash -= loan.principal;
    borrower.cash += loan.principal;
  }
  return loan;
}

export function loanRateOf(w: WorldState, loan: Loan): number {
  return loan.rateType === 'VARIABLE' ? riskFreeRate(w, loan.economyId) + loan.spread : loan.fixedRate;
}

export function repayLoan(w: WorldState, loanId: Id, amount?: number): number {
  const loan = w.loans[loanId];
  if (!loan || loan.status !== 'ACTIVE') throw new EngineError('NO_LOAN', `Loan ${loanId} not active`);
  const borrower = getAccount(w, loan.borrowerAccountId);
  const lender = getAccount(w, loan.lenderAccountId);
  const pay = Math.min(amount ?? loan.principal, loan.principal, Math.max(0, borrower.cash));
  borrower.cash -= pay;
  lender.cash += pay;
  loan.principal -= pay;
  if (loan.principal <= 1e-6) {
    loan.principal = 0;
    loan.status = 'REPAID';
  }
  return pay;
}

/** Interest on cash balances, margin loans, term loans and short borrows — one tick. */
export function accrueInterest(w: WorldState): void {
  const dt = 1 / TICKS_PER_YEAR;
  const sys = getAccount(w, w.systemAccountId);
  for (const a of Object.values(w.accounts)) {
    if (a.id === sys.id || a.status === 'BANKRUPT') continue;
    const base = riskFreeRate(w, a.economyId);
    const comp = companyOfAccount(w, a.id);
    if (a.cash > 0) {
      if (comp?.bank) continue; // banks earn via lending, pay deposits separately
      const i = a.cash * Math.max(0, base - w.config.depositSpread) * dt;
      a.cash += i;
      sys.cash -= i;
      a.stats.interestEarned += i;
      if (comp) comp.accruals.interestIncome += i;
    } else if (a.cash < 0) {
      const i = -a.cash * (base + a.margin.creditSpread) * dt;
      a.cash -= i;
      const lender = a.margin.lenderBankCompanyId ? w.companies[a.margin.lenderBankCompanyId] : undefined;
      const lenderAcct = lender && lender.status === 'ACTIVE' ? w.accounts[lender.accountId] : undefined;
      (lenderAcct ?? sys).cash += i;
      if (lender?.status === 'ACTIVE') lender.accruals.interestIncome += i;
      a.stats.interestPaid += i;
      if (comp) comp.accruals.interestExpense += i;
    }
    accrueBorrowFees(w, a, sys);
    accrueCurrencyCarry(w, a, sys);
  }
  for (const loan of Object.values(w.loans)) {
    if (loan.status !== 'ACTIVE') continue;
    const borrower = w.accounts[loan.borrowerAccountId];
    const lender = w.accounts[loan.lenderAccountId];
    if (!borrower || !lender) continue;
    const i = loan.principal * loanRateOf(w, loan) * dt;
    borrower.cash -= i;
    lender.cash += i;
    loan.interestPaid += i;
    borrower.stats.interestPaid += i;
    lender.stats.interestEarned += i;
    const bc = companyOfAccount(w, borrower.id);
    const lc = companyOfAccount(w, lender.id);
    if (bc) bc.accruals.interestExpense += i;
    if (lc) lc.accruals.interestIncome += i;
  }
}

function accrueBorrowFees(w: WorldState, a: Account, sys: Account): void {
  for (const [iid, p] of Object.entries(a.positions)) {
    if (p.qty >= 0) continue;
    const inst = w.instruments[iid];
    if (!inst || inst.kind === 'FUTURE' || inst.delisted) continue;
    const rateEcon = inst.kind === 'FX_SPOT' ? inst.baseEconomyId : inst.economyId;
    const r = riskFreeRate(w, rateEcon) + inst.borrowSpread + a.margin.borrowSpread;
    const fee = (-p.qty * markPrice(w, iid) * inst.multiplier * Math.max(0, r)) / w.config.borrowFeeDivisor;
    a.cash -= fee;
    sys.cash += fee;
    a.stats.borrowFeesPaid += fee;
    const comp = companyOfAccount(w, a.id);
    if (comp) comp.accruals.interestExpense += fee;
  }
}

/** Long foreign-currency balances earn that currency's base rate (the carry trade leg). */
function accrueCurrencyCarry(w: WorldState, a: Account, sys: Account): void {
  for (const [iid, p] of Object.entries(a.positions)) {
    if (p.qty <= 0) continue;
    const inst = w.instruments[iid];
    if (!inst || inst.kind !== 'FX_SPOT') continue;
    const econ = w.economies[inst.baseEconomyId];
    if (!econ || a.id === econ.centralBankAccountId) continue;
    const i = (p.qty * markPrice(w, iid) * Math.max(0, econ.baseRate - w.config.depositSpread)) / TICKS_PER_YEAR;
    a.cash += i;
    sys.cash -= i;
    a.stats.interestEarned += i;
  }
}

/** Banks fund margin loans from their own cash: keep the bank's cash in sync with call-loan balances. */
export function syncCallLoans(w: WorldState): void {
  for (const c of Object.values(w.companies)) {
    if (!c.bank || c.status !== 'ACTIVE') continue;
    let outstanding = 0;
    for (const a of Object.values(w.accounts)) if (a.margin.lenderBankCompanyId === c.id && a.cash < 0) outstanding += -a.cash;
    const delta = outstanding - c.bank.callLoansFunded;
    const acct = w.accounts[c.accountId];
    if (acct) acct.cash -= delta;
    c.bank.callLoansFunded = outstanding;
  }
}

/** Bank pays interest on deposits & wholesale funding (to the outside world). */
export function accrueBankFunding(w: WorldState): void {
  const sys = getAccount(w, w.systemAccountId);
  for (const c of Object.values(w.companies)) {
    if (!c.bank || c.status !== 'ACTIVE') continue;
    const acct = w.accounts[c.accountId];
    if (!acct) continue;
    const base = riskFreeRate(w, c.economyId);
    const i = (c.bank.deposits * Math.max(0, base - c.bank.depositSpread) + c.bank.wholesaleFunding * (base + 0.005)) / TICKS_PER_YEAR;
    acct.cash -= i;
    sys.cash += i;
    c.accruals.interestExpense += i;
  }
}
