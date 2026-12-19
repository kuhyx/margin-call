/// Credit Default Swaps. Protection buyer pays a running premium each tick;
/// on the reference entity's bankruptcy the seller pays Par − Recovery.
/// Naked CDS (buyer holds no reference debt) is allowed.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/pricing.dart';

double cdsQuoteBps(WorldState w, String referenceCompanyId) {
  final c = w.companies[referenceCompanyId];
  if (c == null || c.status != 'ACTIVE') return 10000;
  return ratingCdsBps[c.rating]!;
}

String? cdsDealerAccountId(WorldState w) {
  // Default CDS writer: the first active insurer, else the first active bank.
  for (final kind in const ['INSURER', 'BANK']) {
    for (final c in w.companies.values) {
      if (c.kind == kind && c.status == 'ACTIVE') return c.accountId;
    }
  }
  return null;
}

CdsContract buyCds(
  WorldState w, {
  required String buyerAccountId,
  required String referenceCompanyId,
  required double notional,
  required double years,
  String? sellerAccountId,
}) {
  final ref = getCompany(w, referenceCompanyId);
  if (ref.status != 'ACTIVE') {
    throw EngineError(
      'REF_DEFAULTED',
      'Reference entity has already defaulted',
    );
  }
  final sellerId = sellerAccountId ?? cdsDealerAccountId(w);
  if (sellerId == null || sellerId.isEmpty) {
    throw EngineError('NO_CDS_DEALER', 'No CDS protection seller available');
  }
  if (sellerId == buyerAccountId) {
    throw EngineError('SELF_CDS', 'Cannot buy protection from yourself');
  }
  if (sellerId == ref.accountId) {
    throw EngineError(
      'WRONG_WAY',
      'Reference entity cannot write protection on itself',
    );
  }
  getAccount(w, buyerAccountId);
  final c = CdsContract(
    id: newId(w, 'CDS'),
    buyerAccountId: buyerAccountId,
    sellerAccountId: sellerId,
    referenceCompanyId: ref.id,
    notional: notional,
    spreadBps: cdsQuoteBps(w, ref.id),
    startTick: w.tick,
    maturityTick: w.tick + jsRound(years * ticksPerYear).toInt(),
    status: 'ACTIVE',
    premiumPaid: 0,
    payout: 0,
  );
  w.cds[c.id] = c;
  return c;
}

void accrueCdsPremiums(WorldState w) {
  for (final c in w.cds.values) {
    if (c.status != 'ACTIVE') continue;
    if (w.tick >= c.maturityTick) {
      c.status = 'EXPIRED';
      continue;
    }
    final prem = (c.notional * c.spreadBps) / 10000 / ticksPerYear;
    final buyer = w.accounts[c.buyerAccountId];
    final seller = w.accounts[c.sellerAccountId];
    if (buyer == null || seller == null) continue;
    buyer.cash -= prem;
    seller.cash += prem;
    c.premiumPaid += prem;
  }
}

/// Credit event: settle all CDS referencing `companyId` at Par − Recovery.
double triggerCds(WorldState w, String companyId, double recoveryRate) {
  var total = 0.0;
  for (final c in w.cds.values) {
    if (c.status != 'ACTIVE' || c.referenceCompanyId != companyId) continue;
    final seller = w.accounts[c.sellerAccountId];
    final buyer = w.accounts[c.buyerAccountId];
    c
      ..status = 'TRIGGERED'
      ..recoveryRate = recoveryRate;
    if (seller == null || buyer == null || seller.status == 'BANKRUPT') {
      emit(
        w,
        'CDS_PAYOUT',
        'CDS ${c.id} worthless: protection seller already failed',
        {'contract': c.id, 'payout': 0},
        'warn',
      );
      continue;
    }
    final payout = c.notional * (1 - recoveryRate);
    seller.cash -= payout;
    buyer.cash += payout;
    buyer.stats.cdsPayoutsReceived += payout;
    c.payout = payout;
    total += payout;
    w.counters.cdsPayouts += 1;
    w.counters.cdsPayoutNotional += payout;
    final naked = !holdsReferenceDebt(w, c.buyerAccountId, companyId);
    emit(
      w,
      'CDS_PAYOUT',
      'CDS on ${w.companies[companyId]?.name ?? companyId} pays '
          '${jsFixed(payout, 0)} (par − ${jsFixed(recoveryRate * 100, 0)}% '
          'recovery)${naked ? ' to NAKED protection holder' : ''}',
      {
        'contract': c.id,
        'payout': payout,
        'recoveryRate': recoveryRate,
        'naked': naked,
        'buyer': c.buyerAccountId,
        'seller': c.sellerAccountId,
      },
      'critical',
    );
  }
  return total;
}

/// Does the account hold any bonds or loans of the reference company?
bool holdsReferenceDebt(WorldState w, String accountId, String companyId) {
  final acct = w.accounts[accountId];
  final comp = w.companies[companyId];
  if (acct == null || comp == null) return false;
  for (final e in acct.positions.entries) {
    final inst = w.instruments[e.key];
    if (inst is BondInstrument &&
        inst.issuerAccountId == comp.accountId &&
        e.value.qty > 0) {
      return true;
    }
  }
  for (final l in w.loans.values) {
    if (l.lenderAccountId == accountId &&
        l.borrowerAccountId == comp.accountId) {
      return true;
    }
  }
  return false;
}

/// Buyer-side MTM ≈ (current spread − contract spread) × notional × remaining
/// years.
double cdsMtm(WorldState w, CdsContract c) {
  if (c.status != 'ACTIVE') return 0;
  final years = math.max(0, c.maturityTick - w.tick) / ticksPerYear;
  final cur = cdsQuoteBps(w, c.referenceCompanyId);
  final pd = math.min(1, (cur / 10000) * years);
  return math.min(
    c.notional * 0.95,
    ((cur - c.spreadBps) / 10000) * c.notional * years * (1 - pd / 2),
  );
}

double cdsMtmForAccount(WorldState w, String accountId) {
  var v = 0.0;
  for (final c in w.cds.values) {
    if (c.status != 'ACTIVE') continue;
    if (c.buyerAccountId == accountId) {
      v += cdsMtm(w, c);
    } else if (c.sellerAccountId == accountId) {
      v -= cdsMtm(w, c);
    }
  }
  return v;
}
