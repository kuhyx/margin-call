/// Physical commodities & physically-settled futures.
///
///   Storage_Cost_Per_Tick = C0 + k / (1 − utilization)²,
///   utilization = inventory / Max_Storage_Capacity
///
/// At Expiry_Tick every open long must take delivery into its own leased
/// storage; units it cannot store incur `Default_Delivery_Penalty` per unit.
/// Shorts must deliver from inventory or pay the same penalty. That asymmetry
/// is what forces unstored longs to dump contracts below zero when tanks are
/// full.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/pricing.dart';

FutureInstrument? frontFuture(WorldState w, String commodityId) {
  FutureInstrument? best;
  for (final i in w.instruments.values) {
    if (i is! FutureInstrument || i.commodityId != commodityId || i.settled) {
      continue;
    }
    if (best == null || i.expiryTick < best.expiryTick) best = i;
  }
  return best;
}

List<FutureInstrument> futuresCurve(WorldState w, String commodityId) {
  final list = w.instruments.values
      .whereType<FutureInstrument>()
      .where((i) => i.commodityId == commodityId)
      .toList();
  return stableSort(list, (a, b) => cmpNum(a.expiryTick, b.expiryTick));
}

/// Value of one physical unit in storage: the nearest live (non-expiring)
/// contract's mark.
double physicalMark(WorldState w, String commodityId) {
  final curve = futuresCurve(
    w,
    commodityId,
  ).where((f) => !f.settled && f.expiryTick > w.tick).toList();
  FutureInstrument? ref;
  for (final f in curve) {
    if (f.expiryTick - w.tick > 8) {
      ref = f;
      break;
    }
  }
  ref ??= curve.isEmpty ? null : curve[0];
  if (ref != null) return markPrice(w, ref.id);
  return w.commodities[commodityId]?.longRunPrice ?? 0;
}

double currentStorageCost(WorldState w, String commodityId) {
  final c = w.commodities[commodityId];
  if (c == null) return 0;
  return storageCostPerTick(
    c.storageC0,
    c.storageK,
    storageUtilization(w, commodityId),
  );
}

double freeStorage(WorldState w, String accountId, String commodityId) {
  final lease = w.accounts[accountId]?.storage[commodityId];
  return lease != null ? math.max(0, lease.capacity - lease.inventory) : 0;
}

/// Per-tick physical flows (industry production/consumption) and storage fee
/// charges.
void commodityTick(WorldState w) {
  for (final c in w.commodities.values) {
    final used = storageUsed(w, c.id);
    final room = math.max(0, c.maxStorageCapacity - used);
    final net = (c.productionPerTick - c.consumptionPerTick).toDouble();
    // Production is shut in once tanks are physically full.
    final delta = net > 0
        ? math.min(net, room)
        : math.max(net, -c.industryInventory);
    c.industryInventory += delta;
    final cost = currentStorageCost(w, c.id);
    c.lastStorageCost = cost;
    final sys = w.accounts[w.systemAccountId];
    for (final a in w.accounts.values) {
      final lease = a.storage[c.id];
      if (lease == null || lease.inventory <= 0) continue;
      final fee = lease.inventory * cost;
      a.cash -= fee;
      a.stats.storageFeesPaid += fee;
      if (sys != null) sys.cash += fee;
    }
  }
}

/// Physically settle every future expiring at the current tick.
void settleExpiringFutures(WorldState w) {
  for (final inst in w.instruments.values) {
    if (inst is! FutureInstrument || inst.settled || inst.expiryTick > w.tick) {
      continue;
    }
    settleFuture(w, inst);
  }
}

void settleFuture(WorldState w, FutureInstrument fut) {
  final c = w.commodities[fut.commodityId];
  final book = w.books[fut.id];
  final finalPx = book?.lastPrice ?? fut.referencePrice;
  final penalty = c?.deliveryPenalty ?? 0;
  final sys = getAccount(w, w.systemAccountId);
  var penaltiesTotal = 0.0;
  var delivered = 0.0;
  for (final a in w.accounts.values) {
    final p = a.positions[fut.id];
    if (p == null || p.qty == 0) continue;
    final units = p.qty.abs() * fut.contractSize;
    final lease = a.storage.putIfAbsent(
      fut.commodityId,
      () =>
          StorageLease(commodityId: fut.commodityId, capacity: 0, inventory: 0),
    );
    var shortfall = 0.0;
    if (p.qty > 0) {
      final store = math.min(
        units,
        math.max(0, lease.capacity - lease.inventory),
      );
      lease.inventory += store;
      delivered += store;
      shortfall = units - store;
      // Units nobody can store are dumped back to the industry (at the
      // holder's cost).
      if (c != null) c.industryInventory += 0;
    } else {
      final give = math.min(units, lease.inventory);
      lease.inventory -= give;
      shortfall = units - give;
    }
    if (shortfall > 0 && !a.unlimited) {
      final fee = shortfall * penalty;
      a.cash -= fee;
      sys.cash += fee;
      a.stats.deliveryPenaltiesPaid += fee;
      penaltiesTotal += fee;
      w.counters.deliveryPenalties += 1;
      emit(
        w,
        'DELIVERY_PENALTY',
        '${a.name} could not ${p.qty > 0 ? 'store' : 'deliver'} '
            '${jsFixed(shortfall, 0)} ${c?.unit ?? 'units'} of ${fut.symbol}: '
            'penalty ${jsFixed(fee, 0)}',
        {
          'accountId': a.id,
          'instrumentId': fut.id,
          'shortfall': shortfall,
          'fee': fee,
        },
        'critical',
      );
    }
    if (lease.capacity == 0 && lease.inventory == 0) {
      a.storage.remove(fut.commodityId);
    }
    p.realizedPnl += p.qty * (finalPx - p.avgCost) * fut.multiplier;
    a.positions.remove(fut.id);
  }
  fut
    ..settled = true
    ..delisted = true
    ..finalSettlementPrice = finalPx;
  if (book != null) {
    book
      ..bids = []
      ..asks = []
      ..stops = [];
  }
  emit(
    w,
    'FUTURE_EXPIRY',
    '${fut.symbol} expired & physically settled at ${jsFixed(finalPx, 2)} '
        '(${jsFixed(delivered, 0)} delivered, '
        'penalties ${jsFixed(penaltiesTotal, 0)})',
    {
      'instrumentId': fut.id,
      'finalPrice': finalPx,
      'delivered': delivered,
      'penalties': penaltiesTotal,
    },
    finalPx < 0 ? 'critical' : 'info',
  );
}

void leaseStorage(
  WorldState w,
  String accountId,
  String commodityId,
  double capacity,
) {
  final c = w.commodities[commodityId];
  if (c == null) throw Exception('Unknown commodity $commodityId');
  final a = getAccount(w, accountId);
  var leased = 0.0;
  for (final acct in w.accounts.values) {
    leased += acct.storage[commodityId]?.capacity ?? 0;
  }
  final free = math.max(0, c.maxStorageCapacity - c.industryInventory - leased);
  final take = math.min(capacity, free);
  a.storage
          .putIfAbsent(
            commodityId,
            () => StorageLease(
              commodityId: commodityId,
              capacity: 0,
              inventory: 0,
            ),
          )
          .capacity +=
      take;
}

/// Inject physical units into an account's storage (scenario setup /
/// production).
double addInventory(
  WorldState w,
  String accountId,
  String commodityId,
  double units,
) {
  final lease = getAccount(w, accountId).storage[commodityId];
  if (lease == null) return 0;
  final add = math.max(
    -lease.inventory,
    math.min(units, lease.capacity - lease.inventory),
  );
  lease.inventory += add;
  return add;
}
