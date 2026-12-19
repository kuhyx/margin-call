import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

FutureInstrument fut(
  WorldState w,
  String id,
  int expiry, {
  String commodity = 'OIL',
  double price = 50,
}) => addFuture(
  w,
  id: id,
  symbol: id,
  commodityId: commodity,
  economyId: 'US',
  expiryTick: expiry,
  contractSize: 10,
  price: price,
);

InstWorld oilWorld({double inventory = 500}) {
  final iw = instWorld();
  iw.w.commodities['OIL'] = CommodityState(
    id: 'OIL',
    name: 'Oil',
    unit: 'bbl',
    maxStorageCapacity: 1000,
    industryInventory: inventory,
    productionPerTick: 10,
    consumptionPerTick: 4,
    storageC0: 0.01,
    storageK: 0.001,
    deliveryPenalty: 5,
    longRunPrice: 50,
    lastStorageCost: 0,
  );
  return iw;
}

void pos(Account a, String id, double qty, [double avg = 40]) =>
    a.positions[id] = Position(qty: qty, avgCost: avg, realizedPnl: 0);

void main() {
  test('frontFuture / futuresCurve pick and order by expiry', () {
    final w = oilWorld().w;
    expect(frontFuture(w, 'OIL'), isNull);
    fut(w, 'F2', 200);
    final f1 = fut(w, 'F1', 100);
    fut(w, 'G1', 50, commodity: 'GAS');
    expect(frontFuture(w, 'OIL')!.id, 'F1');
    expect(futuresCurve(w, 'OIL').map((f) => f.id), ['F1', 'F2']);
    f1.settled = true;
    expect(frontFuture(w, 'OIL')!.id, 'F2');
    expect(futuresCurve(w, 'OIL').map((f) => f.id), ['F1', 'F2']);
  });

  test('physicalMark: first contract >8 ticks out, nearest, long-run, 0', () {
    final w = oilWorld().w;
    expect(physicalMark(w, 'OIL'), 50); // empty curve -> long-run price
    expect(physicalMark(w, 'NOPE'), 0);
    final near = fut(w, 'N', 5, price: 41);
    expect(physicalMark(w, 'OIL'), 41); // only expiring soon: curve[0]
    fut(w, 'M', 100, price: 47);
    fut(w, 'L', 300, price: 52);
    expect(physicalMark(w, 'OIL'), 47);
    w.tick = 95; // M is now within 8 ticks; L is the first beyond
    expect(physicalMark(w, 'OIL'), 52);
    w.tick = 101; // N and M expired from the live curve
    near.settled = true;
    expect(physicalMark(w, 'OIL'), 52);
  });

  test('currentStorageCost = C0 + k/(1-u)^2; freeStorage', () {
    final iw = oilWorld();
    final w = iw.w;
    expect(currentStorageCost(w, 'NOPE'), 0);
    expect(currentStorageCost(w, 'OIL'), closeTo(0.01 + 0.001 / 0.25, 1e-12));
    w.commodities['OIL']!.industryInventory = 1000;
    expect(currentStorageCost(w, 'OIL'), closeTo(0.01 + 0.001 / 1e-6, 1e-6));
    expect(freeStorage(w, iw.a, 'OIL'), 0);
    expect(freeStorage(w, 'nobody', 'OIL'), 0);
    w.accounts[iw.a]!.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 100,
      inventory: 30,
    );
    expect(freeStorage(w, iw.a, 'OIL'), 70);
  });

  test('commodityTick: production capped by room, storage fees to system', () {
    final iw = oilWorld(inventory: 995);
    final w = iw.w;
    final a = w.accounts[iw.a]!;
    a.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 10,
      inventory: 0,
    );
    final b = w.accounts[iw.b]!;
    b.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 10,
      inventory: 2,
    );
    final c = w.commodities['OIL']!;
    final sys = w.accounts[w.systemAccountId]!;
    final sys0 = sys.cash;
    final bCash = b.cash;
    commodityTick(w);
    // used = 995 + 2 = 997, room 3 -> net 6 clipped to 3
    expect(c.industryInventory, 998);
    final cost = currentStorageCost(w, 'OIL');
    expect(c.lastStorageCost, cost);
    expect(b.cash, closeTo(bCash - 2 * cost, 1e-9));
    expect(b.stats.storageFeesPaid, closeTo(2 * cost, 1e-9));
    expect(sys.cash, closeTo(sys0 + 2 * cost, 1e-9));
    expect(a.stats.storageFeesPaid, 0);
    // consumption exceeds production: draws down, floored at zero
    c
      ..productionPerTick = 0
      ..consumptionPerTick = 5000;
    commodityTick(w);
    expect(c.industryInventory, 0);
    // no system account: fees still charged
    w.accounts.remove(w.systemAccountId);
    final bCash2 = b.cash;
    commodityTick(w);
    expect(b.cash, lessThan(bCash2));
  });

  test('settleExpiringFutures: long stores what it can, pays penalty', () {
    final iw = oilWorld();
    final w = iw.w;
    final f = fut(w, 'F1', 10);
    final later = fut(w, 'F2', 500);
    final a = w.accounts[iw.a]!;
    final b = w.accounts[iw.b]!;
    // A long 5 contracts = 50 bbl, storage room 20 -> shortfall 30 * 5 = 150
    pos(a, f.id, 5, 40);
    a.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 20,
      inventory: 0,
    );
    // B short 3 contracts = 30 bbl, inventory 12 -> shortfall 18 * 5 = 90
    pos(b, f.id, -3, 60);
    b.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 0,
      inventory: 12,
    );
    pos(a, later.id, 1);
    w.books[f.id]!.lastPrice = 55;
    final aCash = a.cash;
    final bCash = b.cash;
    final sys = w.accounts[w.systemAccountId]!;
    final sys0 = sys.cash;
    w.tick = 10;
    settleExpiringFutures(w);
    expect(f.settled, isTrue);
    expect(f.delisted, isTrue);
    expect(f.finalSettlementPrice, 55);
    expect(later.settled, isFalse);
    expect(a.positions.containsKey(f.id), isFalse);
    expect(a.positions.containsKey(later.id), isTrue);
    expect(a.storage['OIL']!.inventory, 20);
    expect(a.cash, aCash - 150);
    expect(a.stats.deliveryPenaltiesPaid, 150);
    expect(b.cash, bCash - 90);
    expect(b.storage.containsKey('OIL'), isFalse); // empty lease dropped
    expect(sys.cash, sys0 + 240);
    expect(w.counters.deliveryPenalties, 2);
    final penalties = w.events.where((e) => e.type == 'DELIVERY_PENALTY');
    expect(penalties.length, 2);
    expect(penalties.first.headline, contains('could not store 30 bbl of F1'));
    expect(penalties.last.headline, contains('could not deliver 18 bbl'));
    expect(penalties.first.severity, 'critical');
    final ex = w.events.last;
    expect(ex.type, 'FUTURE_EXPIRY');
    expect(ex.severity, 'info');
    expect(ex.headline, contains('expired & physically settled at 55.00'));
    expect(ex.headline, contains('20 delivered, penalties 240'));
    // settled futures are not settled twice
    final n = w.events.length;
    settleExpiringFutures(w);
    expect(w.events.length, n);
  });

  test('settleFuture: unlimited accounts, negative price, book cleared', () {
    final iw = oilWorld();
    final w = iw.w;
    final f = fut(w, 'F1', 10, price: -20);
    final a = w.accounts[iw.a]!..unlimited = true;
    pos(a, f.id, 2, 10);
    pos(w.accounts[iw.b]!, f.id, 0); // zero qty skipped
    final cash = a.cash;
    settleFuture(w, f);
    // unlimited: no penalty; lease created w/ zero capacity is removed again
    expect(a.cash, cash);
    expect(a.storage, isEmpty);
    expect(w.events.where((e) => e.type == 'DELIVERY_PENALTY'), isEmpty);
    expect(w.events.last.severity, 'critical');
    expect(w.events.last.headline, contains('at -20.00'));
    expect(w.books[f.id]!.bids, isEmpty);
    expect(w.books[f.id]!.stops, isEmpty);
    expect(f.finalSettlementPrice, -20); // no trades: reference price
  });

  test('settleFuture realizes pnl and tolerates unknown commodity', () {
    final iw = instWorld();
    final w = iw.w;
    final f = fut(w, 'F1', 10, commodity: 'GHOST', price: 45);
    w.books.remove(f.id);
    final a = w.accounts[iw.a]!;
    pos(a, f.id, 1, 40);
    final p = a.positions[f.id]!;
    final cash = a.cash;
    settleFuture(w, f);
    expect(p.realizedPnl, (45 - 40) * 10);
    // penalty is zero without a commodity: charged 0, event still emitted
    expect(a.cash, cash);
    expect(w.events.last.type, 'FUTURE_EXPIRY');
    expect(w.events[w.events.length - 2].headline, contains('10 units of F1'));
  });

  test('leaseStorage is capped by free capacity; addInventory clamps', () {
    final iw = oilWorld();
    final w = iw.w;
    expect(() => leaseStorage(w, iw.a, 'NOPE', 1), throwsException);
    leaseStorage(w, iw.a, 'OIL', 200);
    expect(w.accounts[iw.a]!.storage['OIL']!.capacity, 200);
    leaseStorage(w, iw.b, 'OIL', 1000); // 1000 - 500 - 200 = 300 free
    expect(w.accounts[iw.b]!.storage['OIL']!.capacity, 300);
    leaseStorage(w, iw.a, 'OIL', 50); // none left: adds 0
    expect(w.accounts[iw.a]!.storage['OIL']!.capacity, 200);
    expect(addInventory(w, iw.a, 'OIL', 150), 150);
    expect(addInventory(w, iw.a, 'OIL', 150), 50); // only 50 room
    expect(addInventory(w, iw.a, 'OIL', -500), -200);
    expect(addInventory(w, iw.a, 'GAS', 5), 0); // no lease
    expect(w.accounts[iw.a]!.storage['OIL']!.inventory, 0);
  });
}
