/// Credit ratings: model rating from leverage/coverage (banks: capital ratio)
/// and rating migration.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/pricing.dart';

double annualEbitdaEstimate(WorldState w, Company c) {
  final gap = w.economies[c.economyId]?.outputGap ?? 0;
  return c.revenueRunRate * math.max(0.0, 1 + c.gdpBeta * gap) * c.ebitdaMargin;
}

/// Bank capital ratio = book equity / total assets.
double bankCapitalRatio(WorldState w, Company c) {
  final book = companyBookValueFast(w, c);
  final acct = w.accounts[c.accountId];
  final bank = c.bank;
  if (acct == null || bank == null) return 1;
  final assets =
      book + bank.deposits + bank.wholesaleFunding + _otherDebt(w, c);
  return assets > 0 ? book / assets : -1;
}

double _otherDebt(WorldState w, Company c) {
  final bank = c.bank;
  // coverage:ignore-start
  // Unreachable: only called from bankCapitalRatio, which checks bank first.
  if (bank == null) return companyDebt(w, c);
  // coverage:ignore-end
  return companyDebt(w, c) - bank.deposits - bank.wholesaleFunding;
}

String modelRating(WorldState w, Company c) {
  if (c.status == 'BANKRUPT') return 'D';
  if (c.bank != null) {
    final cap = bankCapitalRatio(w, c);
    if (cap >= 0.12) return 'AA';
    if (cap >= 0.09) return 'A';
    if (cap >= 0.06) return 'BBB';
    if (cap >= 0.04) return 'BB';
    if (cap >= 0.025) return 'B';
    if (cap >= 0.01) return 'CCC';
    if (cap > 0) return 'CC';
    return 'C';
  }
  final debt = companyDebt(w, c);
  final ebitda = annualEbitdaEstimate(w, c);
  final interest = annualInterestBurden(w, c.accountId);
  final book = companyBookValueFast(w, c);
  if (debt <= 1) return book > 0 ? 'AA' : 'B';
  final lev = ebitda > 0 ? debt / ebitda : 99.0;
  final cov = interest > 0 ? ebitda / interest : 99.0;
  var score = 0;
  score += lev < 1
      ? 0
      : lev < 2
      ? 1
      : lev < 3
      ? 2
      : lev < 4
      ? 3
      : lev < 5
      ? 4
      : lev < 6.5
      ? 5
      : lev < 9
      ? 6
      : 7;
  score += cov > 12
      ? 0
      : cov > 8
      ? 1
      : cov > 5
      ? 2
      : cov > 3
      ? 3
      : cov > 2
      ? 4
      : cov > 1.2
      ? 5
      : cov > 0.8
      ? 6
      : 7;
  if (book < 0) score += 3;
  return ratingFromIndex(score / 2);
}

void reviewRating(WorldState w, Company c) {
  final target = modelRating(w, c);
  final cur = ratingIndex(c.rating);
  final tgt = ratingIndex(target);
  if (tgt == cur) return;
  final next = ratingFromIndex(
    (tgt > cur ? math.min(tgt, cur + 3) : math.max(tgt, cur - 1)).toDouble(),
  );
  setCompanyRating(w, c, next);
}

void setCompanyRating(WorldState w, Company c, String next) {
  if (next == c.rating) return;
  final down = ratingIndex(next) > ratingIndex(c.rating);
  emit(
    w,
    'RATING_CHANGE',
    '${c.name} ${down ? 'downgraded' : 'upgraded'} ${c.rating} → $next',
    {'companyId': c.id, 'from': c.rating, 'to': next},
    down ? 'warn' : 'info',
  );
  if (down) w.counters.ratingDowngrades += 1;
  c.rating = next;
  c.ratingHistory.add(RatingChange(tick: w.tick, rating: next));
  for (final inst in w.instruments.values) {
    if (inst is BondInstrument &&
        inst.issuerCompanyId == c.id &&
        !inst.defaulted) {
      inst.rating = next;
    }
  }
}
