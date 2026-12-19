/// Real estate, mortgages and Mortgage-Backed Securities.
///
/// Property prices are a fundamentals-driven index (rent / financing cost,
/// extrapolative momentum, foreclosure overhang) — not a random walk.
/// Mortgage pools default as payment burden rises above affordability
/// (variable rates reset with r_base) and as borrowers go into negative
/// equity. Losses flow bottom-up through MBS tranches, whose ratings follow
/// expected loss.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/macro/central_bank.dart';
import 'package:margin_call/engine/market/pricing.dart';

const double _dtDay = ticksPerDay / ticksPerYear;

void stepPropertyMarketDay(WorldState w, PropertyMarket pm, Economy e) {
  final mRate = averageMortgageRate(w, e);
  e.mortgageRate = mRate;
  final rent = pm.rentalYield * pm.initialPriceIndex;
  final fundamental = (rent / math.max(0.02, mRate)) * (1 + 0.8 * e.outputGap);
  final valuationPull = 0.25 * (fundamental / pm.priceIndex - 1);
  final overhangDrag =
      -0.8 *
      (pm.foreclosureOverhang / math.max(1, _totalUnits(w, pm.economyId)));
  final annualChange = clamp(
    0.7 * pm.momentum + valuationPull + overhangDrag + 0.3 * e.outputGap,
    -0.6,
    0.4,
  );
  pm.priceIndex = math.max(
    0.05 * pm.initialPriceIndex,
    pm.priceIndex * (1 + annualChange * _dtDay),
  );
  pm.momentum = 0.96 * pm.momentum + 0.04 * annualChange;
  pm.foreclosureOverhang *= 1 - 0.03;
  // Rental income to property owners (daily).
  for (final a in w.accounts.values) {
    final units = a.properties[pm.economyId];
    if (units != null && units != 0) {
      a.cash +=
          units * pm.priceIndex * pm.rentalYield * _dtDay * 0.6 +
          units * rent * _dtDay * 0.4;
    }
  }
}

double _totalUnits(WorldState w, String economyId) {
  var u = 0.0;
  for (final p in w.mortgagePools.values) {
    if (p.economyId == economyId) {
      u += p.originalPrincipal / math.max(1, p.originationPriceIndex);
    }
  }
  return math.max(1, u);
}

double poolPaymentRate(WorldState w, MortgagePool p) {
  final base = w.economies[p.economyId]?.baseRate ?? 0.05;
  return p.variableShare * loanRate(base, p.spread) +
      (1 - p.variableShare) * p.fixedRate;
}

double poolCurrentLtv(WorldState w, MortgagePool p) {
  final pm = w.propertyMarkets[p.economyId];
  final px = pm?.priceIndex ?? p.originationPriceIndex;
  return p.originationLtv *
      (p.principal / math.max(1, p.originalPrincipal)) *
      (p.originationPriceIndex / math.max(1e-9, px));
}

/// Annualized default rate from payment stress, negative equity and
/// unemployment (output gap).
double poolDefaultRate(WorldState w, MortgagePool p) {
  final e = w.economies[p.economyId];
  final pay = poolPaymentRate(w, p);
  final rateStress = math.max(0, pay - p.affordabilityRate);
  final ltv = poolCurrentLtv(w, p);
  final negEquity = math.max(0, ltv - 1);
  final gapStress = math.max(0, -(e?.outputGap ?? 0.0));
  final base = 0.004 + 2.5 * rateStress + 1.2 * negEquity + 0.6 * gapStress;
  return clamp(base * (p.subprime ? 3 : 1), 0, 0.9);
}

void stepMortgagePoolDay(WorldState w, MortgagePool p) {
  if (p.principal <= 1) return;
  final pm = w.propertyMarkets[p.economyId];
  final e = w.economies[p.economyId];
  p.defaultRate = poolDefaultRate(w, p);
  final defaults = p.principal * p.defaultRate * _dtDay;
  final px = pm?.priceIndex ?? p.originationPriceIndex;
  final collateralRecovery = clamp(
    p.recoveryRate *
        (px / p.originationPriceIndex) /
        math.max(0.2, p.originationLtv),
    0,
    0.95,
  );
  final loss = defaults * (1 - collateralRecovery);
  final amort = p.principal * p.amortizationRate * _dtDay;
  p
    ..principal = math.max(0, p.principal - defaults - amort)
    ..cumulativeDefaults += defaults
    ..cumulativeLosses += loss;
  w.counters.mortgageDefaults += defaults;
  if (pm != null) pm.foreclosureOverhang += defaults / math.max(1e-9, px);
  if (e != null && defaults > 0) {
    e.creditImpulse -= (loss / math.max(1, e.gdp)) * 0.5;
  }
  _allocatePoolCashflows(w, p, loss, amort + (defaults - loss));
  if (p.defaultRate > 0.08 && w.tick % (ticksPerDay * 5) == 0) {
    emit(
      w,
      'MORTGAGE_DEFAULTS',
      '${p.name}: defaults running at '
          '${jsFixed(p.defaultRate * 100, 1)}%/yr (payment rate '
          '${jsFixed(poolPaymentRate(w, p) * 100, 1)}%, LTV '
          '${jsFixed(poolCurrentLtv(w, p) * 100, 0)}%)',
      {'poolId': p.id, 'defaultRate': p.defaultRate},
      'warn',
    );
  }
}

/// Losses hit the most junior tranche first; principal returns pay down
/// tranches pro-rata.
void _allocatePoolCashflows(
  WorldState w,
  MortgagePool p,
  double loss,
  double principalReturned,
) {
  final tranches = stableSort(
    p.trancheIds
        .map((id) => w.instruments[id])
        .whereType<MbsInstrument>()
        .toList(),
    (a, b) => cmpNum(a.attachment, b.attachment),
  );
  var remainingLoss = loss;
  for (final t in tranches) {
    if (remainingLoss <= 0) break;
    final trancheFace = t.currentFace * t.unitsOutstanding;
    final hit = math.min(trancheFace, remainingLoss);
    remainingLoss -= hit;
    t.currentFace = math.max(
      0,
      t.currentFace - hit / math.max(1, t.unitsOutstanding),
    );
  }
  final totalFace = tranches.fold<double>(
    0,
    (s, t) => s + t.currentFace * t.unitsOutstanding,
  );
  if (totalFace <= 0) return;
  final sys = w.accounts[w.systemAccountId];
  for (final t in tranches) {
    final share = (t.currentFace * t.unitsOutstanding) / totalFace;
    final perUnit =
        (principalReturned * share) / math.max(1, t.unitsOutstanding);
    t.currentFace = math.max(0, t.currentFace - perUnit);
    _payHolders(w, t.id, perUnit, sys?.id);
  }
}

void _payHolders(
  WorldState w,
  String instrumentId,
  double perUnit,
  String? payerId,
) {
  if (perUnit == 0) return;
  for (final a in w.accounts.values) {
    final q = a.positions[instrumentId]?.qty ?? 0.0;
    if (q == 0) continue;
    a.cash += q * perUnit;
    if (payerId != null && payerId.isNotEmpty) {
      getAccount(w, payerId).cash -= q * perUnit;
    }
  }
}

/// Floating MBS coupons: (r_base + spread) on current face, paid every tick
/// to holders.
void accrueMbsCoupons(WorldState w) {
  for (final inst in w.instruments.values) {
    if (inst is! MbsInstrument || inst.currentFace <= 0) continue;
    final r =
        (w.economies[inst.economyId]?.baseRate ?? 0.0) + inst.couponSpread;
    final perUnit = (inst.currentFace * r) / ticksPerYear;
    for (final a in w.accounts.values) {
      final q = a.positions[inst.id]?.qty ?? 0.0;
      if (q == 0) continue;
      a.cash += q * perUnit;
      final ent = w.entities[a.ownerId];
      final cid = ent?.companyId;
      final comp = cid != null && cid.isNotEmpty ? w.companies[cid] : null;
      if (comp != null) comp.accruals.interestIncome += q * perUnit;
    }
  }
}

/// Ratings follow expected loss, falling at most `maxNotches` per review
/// (agency lag).
void reviewMbsRatings(WorldState w, [int maxNotches = 3]) {
  for (final inst in w.instruments.values) {
    if (inst is! MbsInstrument) continue;
    final el = mbsTrancheExpectedLoss(w, inst);
    final model = inst.currentFace <= 1e-6 ? 'D' : ratingFromExpectedLoss(el);
    final cur = ratingIndex(inst.rating);
    final tgt = ratingIndex(model);
    if (tgt > cur) {
      final next = ratingFromIndex(math.min(tgt, cur + maxNotches).toDouble());
      emit(
        w,
        'RATING_CHANGE',
        '${inst.symbol} downgraded ${inst.rating} → $next '
            '(expected loss ${jsFixed(el * 100, 1)}%)',
        {'instrumentId': inst.id, 'from': inst.rating, 'to': next},
        'warn',
      );
      inst.rating = next;
      w.counters.ratingDowngrades += 1;
    }
  }
}

double buyProperty(
  WorldState w,
  String accountId,
  String economyId,
  double units,
) {
  final pm = w.propertyMarkets[economyId];
  if (pm == null) throw StateError('No property market in $economyId');
  final acct = getAccount(w, accountId);
  final cost =
      units *
      pm.priceIndex *
      (1 + (units >= 0 ? pm.transactionCost : -pm.transactionCost));
  final held = acct.properties[economyId] ?? 0.0;
  if (units < 0 && held + units < -1e-9) {
    throw StateError('Cannot sell more property than held');
  }
  acct.cash -= cost;
  acct.properties[economyId] = held + units;
  if (acct.properties[economyId]!.abs() < 1e-9) {
    acct.properties.remove(economyId);
  }
  return cost;
}
