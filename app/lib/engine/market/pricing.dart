/// Marks & fair values. Marks always come from the order book (last trade
/// clamped into the current spread); fair values are what fundamental agents
/// *believe* — they influence prices only through the orders agents submit.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart' show ratings;
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing_part2.dart';

export 'package:margin_call/engine/market/pricing_part2.dart';

/// Annual credit spread over the risk-free rate by rating.
const Map<String, double> ratingSpread = {
  'AAA': 0.004,
  'AA': 0.006,
  'A': 0.009,
  'BBB': 0.016,
  'BB': 0.03,
  'B': 0.05,
  'CCC': 0.1,
  'CC': 0.18,
  'C': 0.28,
  'D': 0.6,
};

/// CDS running spread quotes (bps / yr) by rating.
const Map<String, double> ratingCdsBps = {
  'AAA': 15,
  'AA': 30,
  'A': 60,
  'BBB': 130,
  'BB': 280,
  'B': 520,
  'CCC': 1000,
  'CC': 2000,
  'C': 3500,
  'D': 9000,
};

int ratingIndex(String r) => ratings.indexOf(r);

/// Takes `num` so callers can pass an int notch index or a double score.
String ratingFromIndex(num i) =>
    ratings[clamp(
      jsRound(i.toDouble()),
      0,
      (ratings.length - 1).toDouble(),
    ).toInt()];

bool isInvestmentGrade(String r) => ratingIndex(r) <= ratingIndex('BBB');

double markPrice(WorldState w, String instrumentId) {
  final inst = w.instruments[instrumentId];
  if (inst == null) return 0;
  if (inst.delisted) return _delistedValue(w, inst);
  final book = w.books[instrumentId];
  if (book == null) return inst.referencePrice;
  final last = book.lastPrice ?? inst.referencePrice;
  final b = bestBid(book);
  final a = bestAsk(book);
  if (b != null && a != null && a >= b) return clamp(last, b, a);
  return last;
}

double _delistedValue(WorldState w, Instrument inst) {
  if (inst is BondInstrument) return inst.defaulted ? 0 : inst.face;
  if (inst is FutureInstrument) return inst.finalSettlementPrice ?? 0.0;
  if (inst is EquityInstrument) {
    final c = w.companies[inst.companyId];
    // Private (unlisted) shells are marked at book value per share.
    if (c != null && c.status == 'ACTIVE') return inst.referencePrice;
  }
  return 0;
}

double riskFreeRate(WorldState w, String economyId) {
  return w.economies[economyId]?.baseRate ?? 0.03;
}

/// YTM-based clean price per unit of a bond (units are quoted per 100 face).
double bondFairPrice(WorldState w, BondInstrument b, [String? ratingOverride]) {
  final rating = ratingOverride ?? b.rating;
  if (b.defaulted || rating == 'D') return b.face * (b.recoveryRate ?? 0.35);
  final ticksLeft = math.max(0, b.maturityTick - w.tick);
  final years = ticksLeft / ticksPerYear;
  final termPremium = math.min(0.015, 0.0025 * years);
  final ytm = math.max(
    0.0005,
    riskFreeRate(w, b.economyId) + termPremium + ratingSpread[rating]!,
  );
  return bondPriceFromYield(b.face, b.couponRate, years, ytm);
}

double bondPriceFromYield(
  double face,
  double couponRate,
  double years,
  double ytm,
) {
  final periods = math.max(0, (years * 4 - 1e-9).ceil());
  final c = (face * couponRate) / 4;
  final y = ytm / 4;
  if (periods == 0) return face;
  var pv = 0.0;
  for (var i = 1; i <= periods; i++) {
    pv += c / fdPow(1 + y, i.toDouble());
  }
  return pv + face / fdPow(1 + y, periods.toDouble());
}

/// Solve for YTM given a price (bisection).
double bondYield(double face, double couponRate, double years, double price) {
  if (price <= 0) return 9.99;
  var lo = -0.05;
  var hi = 5.0;
  for (var i = 0; i < 80; i++) {
    final mid = (lo + hi) / 2;
    if (bondPriceFromYield(face, couponRate, years, mid) > price) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

/// Fraction of the company's annual earnings power: EBIT run-rate minus
/// interest, after tax.
double companyEarningsRunRate(WorldState w, Company c) {
  final econ = w.economies[c.economyId];
  final gap = econ?.outputGap ?? 0.0;
  final revenue = c.revenueRunRate * (1 + c.gdpBeta * gap);
  final ebit =
      revenue * c.ebitdaMargin - c.operatingAssets * c.depreciationRate;
  final interest = annualInterestBurden(w, c.accountId);
  final ebt = ebit - interest;
  final taxRate = c.jurisdiction == 'ONSHORE_HIGH_TAX' ? 0.25 : 0.0;
  return ebt > 0 ? ebt * (1 - taxRate) : ebt;
}

double annualInterestBurden(WorldState w, String accountId) {
  var total = 0.0;
  for (final loan in w.loans.values) {
    if (loan.status != 'ACTIVE' || loan.borrowerAccountId != accountId) {
      continue;
    }
    final rate = loan.rateType == 'VARIABLE'
        ? riskFreeRate(w, loan.economyId) + loan.spread
        : loan.fixedRate;
    total += loan.principal * rate;
  }
  for (final inst in w.instruments.values) {
    if (inst is BondInstrument &&
        inst.issuerAccountId == accountId &&
        !inst.defaulted &&
        !inst.delisted) {
      total += inst.unitsOutstanding * inst.face * inst.couponRate;
    }
  }
  return total;
}

double companyDebt(WorldState w, Company c) {
  var debt = 0.0;
  for (final loan in w.loans.values) {
    if (loan.status == 'ACTIVE' && loan.borrowerAccountId == c.accountId) {
      debt += loan.principal;
    }
  }
  for (final inst in w.instruments.values) {
    if (inst is BondInstrument &&
        inst.issuerAccountId == c.accountId &&
        !inst.defaulted &&
        !inst.delisted) {
      debt += inst.unitsOutstanding * inst.face;
    }
  }
  final bank = c.bank;
  if (bank != null) debt += bank.deposits + bank.wholesaleFunding;
  return debt;
}

/// Fundamental equity value per share (earnings capitalization with a
/// book-value floor).
double equityFairValue(WorldState w, Company c) {
  if (c.status != 'ACTIVE') return 0;
  final eq = w.instruments[c.equityId];
  final shares = math.max<double>(1, c.sharesOutstanding);
  final r =
      riskFreeRate(w, c.economyId) +
      w.config.equityRiskPremium +
      ratingSpread[c.rating]!;
  if (c.kind == 'BANK' ||
      c.kind == 'HOLDING' ||
      c.kind == 'SHELL' ||
      c.kind == 'INSURER') {
    // Book-value driven for financials (book computed by caller-provided
    // helper to avoid cycles)
    final book = companyBookValueFast(w, c);
    return math.max<double>(0, book / shares) * (c.kind == 'BANK' ? 1.1 : 1.0);
  }
  final earnings = companyEarningsRunRate(w, c);
  final g = math.min(c.revenueGrowth, r - 0.03);
  final capitalized = earnings / math.max(0.03, r - g);
  final book = companyBookValueFast(w, c);
  final value = math.max<double>(math.max(capitalized, 0.4 * book), 0);
  final perShare = value / shares;
  // JS `||`: fall back when the per-share value is 0 (or NaN).
  if (perShare != 0 && !perShare.isNaN) return perShare;
  return eq != null ? eq.referencePrice * 0.1 : 0;
}

/// Lightweight book value used by valuation (cash + operating assets +
/// securities at mark − debt − bank liabilities). Ignores nested
/// equity-method subtleties.
double companyBookValueFast(WorldState w, Company c) {
  final acct = w.accounts[c.accountId];
  if (acct == null) return 0;
  var assets = acct.cash + c.operatingAssets;
  for (final MapEntry(key: iid, value: p) in acct.positions.entries) {
    final inst = w.instruments[iid];
    if (inst == null || p.qty == 0) continue;
    if (inst is EquityInstrument && inst.companyId == c.id) {
      continue; // treasury shares
    }
    final px = inst is EquityInstrument && !inst.listed
        ? inst.referencePrice
        : markPrice(w, iid);
    assets += p.qty * px * inst.multiplier;
  }
  for (final loan in w.loans.values) {
    if (loan.status == 'ACTIVE' && loan.lenderAccountId == acct.id) {
      assets += loan.principal;
    }
  }
  if (c.bank != null) assets += bankCallLoans(w, c.id);
  for (final MapEntry(key: econ, value: units) in acct.properties.entries) {
    assets += units * (w.propertyMarkets[econ]?.priceIndex ?? 0.0);
  }
  return assets - companyDebt(w, c);
}

double bankCallLoans(WorldState w, String bankCompanyId) {
  var total = 0.0;
  for (final a in w.accounts.values) {
    if (a.margin.lenderBankCompanyId == bankCompanyId && a.cash < 0) {
      total += -a.cash;
    }
  }
  return total;
}

double fairValue(WorldState w, Instrument inst) {
  switch (inst) {
    case EquityInstrument():
      final c = w.companies[inst.companyId];
      return c != null ? equityFairValue(w, c) : inst.referencePrice;
    case PreferredInstrument():
      return inst.fixedDividend /
          math.max(0.02, riskFreeRate(w, inst.economyId) + 0.03);
    case BondInstrument():
      return bondFairPrice(w, inst);
    case FutureInstrument():
      return commodityFairValue(w, inst);
    case FxSpotInstrument():
      return inst.pppFairValue;
    case MbsInstrument():
      return mbsFairPrice(w, inst);
    case EtfInstrument():
      return etfNav(w, inst);
  }
}

int ticksToQuarterEnd(int tick) => ticksPerQuarter - (tick % ticksPerQuarter);
