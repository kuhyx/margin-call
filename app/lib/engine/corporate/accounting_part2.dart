// Covenant tests, solvency tests, unlisted-reference refresh and bond
// cashflows. Second half of corporate/accounting.ts.
import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/bankruptcy.dart';
import 'package:margin_call/engine/corporate/ratings.dart';
import 'package:margin_call/engine/market/pricing.dart';

void testCovenants(WorldState w, Company c) {
  final ebitda = annualEbitdaEstimate(w, c);
  final debt =
      companyDebt(w, c) -
      (c.bank != null ? c.bank!.deposits + c.bank!.wholesaleFunding : 0);
  final interest = annualInterestBurden(w, c.accountId);
  var breached = false;
  bool check(Covenants cov) =>
      (cov.maxDebtToEbitda != null &&
          (ebitda <= 0 || debt / ebitda > cov.maxDebtToEbitda!)) ||
      (cov.minInterestCoverage != null &&
          interest > 0 &&
          ebitda / interest < cov.minInterestCoverage!);
  for (final l in w.loans.values) {
    if (l.status == 'ACTIVE' &&
        l.borrowerAccountId == c.accountId &&
        check(l.covenants)) {
      breached = true;
    }
  }
  for (final i in w.instruments.values) {
    if (i is BondInstrument &&
        i.issuerCompanyId == c.id &&
        !i.defaulted &&
        check(i.covenants)) {
      breached = true;
    }
  }
  if (!breached) {
    c.covenantBreaches = 0;
    return;
  }
  c.covenantBreaches += 1;
  for (final l in w.loans.values) {
    if (l.status == 'ACTIVE' && l.borrowerAccountId == c.accountId) {
      l.spread += 0.02; // penalty pricing
    }
  }
  emit(
    w,
    'COVENANT_BREACH',
    '${c.name} breaches debt covenants (${c.covenantBreaches} consecutive '
        'quarter${c.covenantBreaches > 1 ? 's' : ''})',
    {'companyId': c.id},
    'warn',
  );
  if (c.covenantBreaches >= 2) {
    // Acceleration: lenders demand repayment; failure to pay = default.
    final acct = getAccount(w, c.accountId);
    final accel = w.loans.values.where(
      (l) => l.status == 'ACTIVE' && l.borrowerAccountId == c.accountId,
    );
    final due = accel.fold<double>(0, (s, l) => s + l.principal);
    if (due > 0 && acct.cash < due) {
      declareBankruptcy(w, c, 'covenant acceleration');
    }
  }
}

void testSolvency(WorldState w, Company c) {
  if (c.status != 'ACTIVE') return;
  final acct = getAccount(w, c.accountId);
  final book = companyBookValueFast(w, c);
  final bank = c.bank;
  if (bank != null) {
    if (book < 0 || acct.cash < -0.02 * bank.initialDeposits) {
      declareBankruptcy(
        w,
        c,
        book < 0 ? 'negative capital' : 'liquidity failure',
      );
    }
    return;
  }
  if (acct.cash < 0 && book < 0) {
    declareBankruptcy(w, c, 'insolvency');
  } else if (acct.cash < -math.max(1, 0.25 * c.operatingAssets)) {
    declareBankruptcy(w, c, 'missed payments');
  }
}

/// Unlisted shells/holdings: reference price = book value per share.
void refreshUnlistedReference(WorldState w, Company c) {
  final eq = w.instruments[c.equityId];
  if (eq == null || eq.listed) return;
  eq.referencePrice = math.max(
    0,
    companyBookValueFast(w, c) / math.max(1, c.sharesOutstanding),
  );
}

/// Quarterly coupons and maturities for all bonds.
void bondCashflows(WorldState w) {
  for (final inst in w.instruments.values) {
    if (inst is! BondInstrument || inst.defaulted || inst.delisted) continue;
    final issuer = w.accounts[inst.issuerAccountId];
    if (issuer == null) continue;
    final mature = w.tick >= inst.maturityTick;
    final couponPerUnit = (inst.face * inst.couponRate) / 4;
    final perUnit = couponPerUnit + (mature ? inst.face : 0);
    final issuerCoId = inst.issuerCompanyId;
    final issuerCo = issuerCoId != null && issuerCoId.isNotEmpty
        ? w.companies[issuerCoId]
        : null;
    for (final holder in w.accounts.values) {
      final q = holder.positions[inst.id]?.qty ?? 0;
      if (q == 0 || holder.id == issuer.id) continue;
      holder.cash += q * perUnit;
      final hc = w.entities[holder.ownerId]?.companyId;
      if (hc != null && hc.isNotEmpty && w.companies[hc] != null) {
        w.companies[hc]!.accruals.interestIncome += q * couponPerUnit;
      }
    }
    issuer.cash -= inst.unitsOutstanding * perUnit;
    if (issuerCo != null) {
      issuerCo.accruals.interestExpense +=
          inst.unitsOutstanding * couponPerUnit;
    }
    if (mature) {
      inst
        ..delisted = true
        ..unitsOutstanding = 0;
      for (final holder in w.accounts.values) {
        holder.positions.remove(inst.id);
      }
    }
  }
}
