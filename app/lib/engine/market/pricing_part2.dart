/// Second half of market/pricing.ts: commodities/storage, ETF NAV and MBS
/// tranche valuation. Re-exported by pricing.dart.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/pricing.dart'
    show markPrice, ratingSpread, riskFreeRate;

/// Fair value of a commodity future at its expiry: spot fair drifts back to
/// the long-run price over time.
double commodityFairValue(WorldState w, FutureInstrument fut) {
  final c = w.commodities[fut.commodityId];
  if (c == null) return fut.referencePrice;
  final util = storageUtilization(w, c.id);
  final glut = clamp((util - 0.6) / 0.4, 0, 1);
  final spotFair = c.longRunPrice * (1 - 0.75 * glut * glut);
  final horizon = math.max(0, fut.expiryTick - w.tick);
  return c.longRunPrice - (c.longRunPrice - spotFair) * fdExp(-horizon / 480);
}

double storageUsed(WorldState w, String commodityId) {
  final c = w.commodities[commodityId];
  if (c == null) return 0;
  var used = c.industryInventory;
  for (final a in w.accounts.values) {
    used += a.storage[commodityId]?.inventory ?? 0.0;
  }
  return used;
}

double storageUtilization(WorldState w, String commodityId) {
  final c = w.commodities[commodityId];
  if (c == null || c.maxStorageCapacity <= 0) return 0;
  return clamp(storageUsed(w, commodityId) / c.maxStorageCapacity, 0, 1);
}

/// Storage_Cost_Per_Tick = C0 + k / (1 − utilization)², utilization capped
/// just below 1.
double storageCostPerTick(double c0, double k, double utilization) {
  final u = clamp(utilization, 0, 0.999);
  return c0 + k / fdPow(1 - u, 2);
}

double etfNav(WorldState w, EtfInstrument etf) {
  var nav = 0.0;
  for (final leg in etf.basket) {
    nav += leg.qtyPerUnit * markPrice(w, leg.instrumentId);
  }
  return nav;
}

/// Expected-loss MBS tranche valuation.
double mbsTrancheExpectedLoss(WorldState w, MbsInstrument m) {
  final pool = w.mortgagePools[m.poolId];
  if (pool == null) return 1;
  const remainingYears = 5;
  final forwardLoss = pool.principal > 0
      ? pool.defaultRate * remainingYears * (1 - pool.recoveryRate * 0.8)
      : 0.0;
  final realized =
      pool.cumulativeLosses / math.max(1.0, pool.originalPrincipal);
  final l =
      realized +
      forwardLoss * (pool.principal / math.max(1.0, pool.originalPrincipal));
  return clamp(
    (l - m.attachment) / math.max(1e-9, m.detachment - m.attachment),
    0,
    1,
  );
}

double mbsFairPrice(WorldState w, MbsInstrument m) {
  final el = mbsTrancheExpectedLoss(w, m);
  final rate = riskFreeRate(w, m.economyId);
  final spread = ratingSpread[m.rating]!;
  final pool = w.mortgagePools[m.poolId];
  final coupon = pool != null
      ? pool.variableShare * (rate + pool.spread) +
            (1 - pool.variableShare) * pool.fixedRate
      : rate;
  final carryAdj = clamp(1 + (coupon - rate - spread) * 3, 0.7, 1.15);
  return math.max<double>(0, m.currentFace * (1 - el) * carryAdj);
}

String ratingFromExpectedLoss(double el) {
  if (el < 0.002) return 'AAA';
  if (el < 0.006) return 'AA';
  if (el < 0.015) return 'A';
  if (el < 0.04) return 'BBB';
  if (el < 0.08) return 'BB';
  if (el < 0.15) return 'B';
  if (el < 0.3) return 'CCC';
  if (el < 0.5) return 'CC';
  if (el < 0.95) return 'C';
  return 'D';
}
