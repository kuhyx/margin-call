// Bankruptcy: distressed liquidation of the estate and the absolute-priority
// waterfall.
import 'dart:math' as math;

import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/ratings.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';

class _Claim {
  _Claim(this.kind, this.id, this.amount, this.tier);

  final String kind; // 'LOAN' | 'BOND' | 'DEPOSIT'
  final String id;
  final double amount;
  final int tier;
}

int _tierOf(String seniority) => seniority == 'SECURED'
    ? 0
    : seniority == 'SENIOR'
    ? 1
    : 2;

/// Chapter-7 style liquidation & absolute-priority waterfall:
///   secured loans -> senior (deposits, senior loans & bonds) -> subordinated
///   -> preferred -> common.
void declareBankruptcy(WorldState w, Company c, String reason) {
  if (c.status != 'ACTIVE') return;
  final acct = getAccount(w, c.accountId);
  final sys = getAccount(w, w.systemAccountId);
  // 1) Liquidate assets at distressed prices into the estate (cash).
  var estate = math.max(0, acct.cash);
  final shortfallCash = math.min(0, acct.cash);
  for (final e in acct.positions.entries.toList()) {
    final iid = e.key;
    final p = e.value;
    final inst = w.instruments[iid];
    if (inst == null || p.qty == 0) continue;
    final px = inst is EquityInstrument && !inst.listed
        ? inst.referencePrice
        : markPrice(w, iid);
    estate += p.qty * px * inst.multiplier * (p.qty > 0 ? 0.7 : 1.1);
    sys.positions[iid] ??= Position(qty: 0, avgCost: px, realizedPnl: 0);
    sys.positions[iid]!.qty += p.qty;
    if (p.qty < 0) inst.shortInterest = math.max(0, inst.shortInterest + p.qty);
    acct.positions.remove(iid);
  }
  for (final e in acct.properties.entries.toList()) {
    final econ = e.key;
    final units = e.value;
    estate += units * (w.propertyMarkets[econ]?.priceIndex ?? 0) * 0.6;
    acct.properties.remove(econ);
  }
  final bank = c.bank;
  if (bank != null) {
    // Call loans to margin clients are assets: transfer them to the system
    // (recovered at 80%).
    estate += bankCallLoans(w, c.id) * 0.8;
    for (final a in w.accounts.values) {
      if (a.margin.lenderBankCompanyId == c.id) {
        a.margin.lenderBankCompanyId = null;
      }
    }
    bank.callLoansFunded = 0;
  }
  for (final l in w.loans.values) {
    if (l.status == 'ACTIVE' && l.lenderAccountId == acct.id) {
      estate += l.principal * 0.6;
      l.lenderAccountId = sys.id;
    }
  }
  estate += c.operatingAssets * 0.35;
  estate += shortfallCash; // unpaid liabilities already incurred
  estate = math.max(0, estate);

  // 2) Build claims by seniority.
  final claims = <_Claim>[];
  for (final l in w.loans.values) {
    if (l.status != 'ACTIVE' || l.borrowerAccountId != acct.id) continue;
    claims.add(_Claim('LOAN', l.id, l.principal, _tierOf(l.seniority)));
  }
  for (final i in w.instruments.values) {
    if (i is! BondInstrument || i.issuerCompanyId != c.id || i.defaulted) {
      continue;
    }
    claims.add(
      _Claim('BOND', i.id, i.unitsOutstanding * i.face, _tierOf(i.seniority)),
    );
  }
  if (bank != null && bank.deposits + bank.wholesaleFunding > 0) {
    claims.add(
      _Claim('DEPOSIT', 'deposits', bank.deposits + bank.wholesaleFunding, 1),
    );
  }

  final recovery = <String, double>{};
  var remaining = estate;
  for (final tier in [0, 1, 2]) {
    final inTier = claims.where((x) => x.tier == tier).toList();
    final total = inTier.fold<double>(0, (s, x) => s + x.amount);
    final pay = math.min(remaining, total);
    for (final cl in inTier) {
      recovery[cl.id] = total > 0 ? pay / total : 1;
    }
    remaining -= pay;
  }
  // 3) Distribute.
  for (final cl in claims) {
    final rr = recovery[cl.id] ?? 0;
    if (cl.kind == 'LOAN') {
      final l = w.loans[cl.id]!;
      final lender = w.accounts[l.lenderAccountId];
      if (lender != null) lender.cash += l.principal * rr;
      final lc = lender != null
          ? w.companies[w.entities[lender.ownerId]?.companyId ?? '']
          : null;
      if (lc?.bank != null) lc!.bank!.loanLosses += l.principal * (1 - rr);
      l
        ..status = 'DEFAULTED'
        ..principal = 0;
    } else if (cl.kind == 'BOND') {
      final b = w.instruments[cl.id]! as BondInstrument
        ..defaulted = true
        ..recoveryRate = rr
        ..rating = 'D';
      for (final holder in w.accounts.values) {
        final q = holder.positions[b.id]?.qty ?? 0;
        if (q != 0) holder.cash += q * b.face * rr;
        if (q != 0) holder.positions.remove(b.id);
      }
      b
        ..delisted = true
        ..shortInterest = 0;
      final bb = w.books[b.id];
      if (bb != null) {
        bb
          ..bids = []
          ..asks = []
          ..stops = [];
      }
    }
  }
  final tier1 = claims.where((x) => x.tier == 1).toList();
  final seniorRr = tier1.isNotEmpty
      ? (recovery[tier1.first.id] ?? 0)
      : remaining > 0
      ? 1.0
      : 0.0;
  // Preferred & common get what's left (usually nothing).
  final equityResidual = remaining;
  if (equityResidual > 0) {
    for (final holder in w.accounts.values) {
      final q = holder.positions[c.equityId]?.qty ?? 0;
      if (q > 0) holder.cash += (q / c.sharesOutstanding) * equityResidual;
    }
  }
  acct.cash = 0;
  if (bank != null) {
    bank
      ..deposits = 0
      ..wholesaleFunding = 0;
  }
  c
    ..status = 'BANKRUPT'
    ..operatingAssets = 0
    ..revenueRunRate = 0
    ..dividendPerShare = 0;
  setCompanyRating(w, c, 'D');
  acct.status = 'BANKRUPT';
  final eq = w.instruments[c.equityId];
  if (eq != null) {
    eq
      ..delisted = true
      ..halted = true;
    final book = w.books[eq.id];
    if (book != null) {
      book
        ..bids = []
        ..asks = []
        ..stops = [];
    }
    // Close out all equity positions at zero (shorts win, longs lose
    // everything).
    for (final holder in w.accounts.values) {
      final p = holder.positions[eq.id];
      if (p == null) continue;
      p.realizedPnl += p.qty * (0 - p.avgCost) * eq.multiplier;
      holder.positions.remove(eq.id);
    }
    eq.shortInterest = 0;
  }
  for (final b in w.books.values) {
    cancelAllForAccount(b, acct.id);
  }
  w.counters.bankruptcies += 1;
  emit(
    w,
    'BANKRUPTCY',
    '${c.name} files for bankruptcy ($reason). '
        'Senior recovery ${jsFixed(seniorRr * 100, 0)}%',
    {'companyId': c.id, 'reason': reason, 'recovery': seniorRr},
    'critical',
  );
  final econ = w.economies[c.economyId];
  if (econ != null) econ.creditImpulse -= bank != null ? 0.06 : 0.01;
  triggerCds(w, c.id, clamp(seniorRr, 0, 1));
}
