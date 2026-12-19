/**
 * Physical commodities & physically-settled futures.
 *
 *   Storage_Cost_Per_Tick = C0 + k / (1 − utilization)²,   utilization = inventory / Max_Storage_Capacity
 *
 * At Expiry_Tick every open long must take delivery into its own leased
 * storage; units it cannot store incur `Default_Delivery_Penalty` per unit.
 * Shorts must deliver from inventory or pay the same penalty. That asymmetry
 * is what forces unstored longs to dump contracts below zero when tanks are full.
 */
import { emit, getAccount } from '../core/world';
import type { FutureInstrument, Id, WorldState } from '../core/types';
import { markPrice, storageCostPerTick, storageUsed, storageUtilization } from '../market/pricing';

export function frontFuture(w: WorldState, commodityId: Id): FutureInstrument | null {
  let best: FutureInstrument | null = null;
  for (const i of Object.values(w.instruments)) {
    if (i.kind !== 'FUTURE' || i.commodityId !== commodityId || i.settled) continue;
    if (!best || i.expiryTick < best.expiryTick) best = i;
  }
  return best;
}

export function futuresCurve(w: WorldState, commodityId: Id): FutureInstrument[] {
  return Object.values(w.instruments)
    .filter((i): i is FutureInstrument => i.kind === 'FUTURE' && i.commodityId === commodityId)
    .sort((a, b) => a.expiryTick - b.expiryTick);
}

/** Value of one physical unit in storage: the nearest live (non-expiring) contract's mark. */
export function physicalMark(w: WorldState, commodityId: Id): number {
  const curve = futuresCurve(w, commodityId).filter((f) => !f.settled && f.expiryTick > w.tick);
  const ref = curve.find((f) => f.expiryTick - w.tick > 8) ?? curve[0];
  if (ref) return markPrice(w, ref.id);
  return w.commodities[commodityId]?.longRunPrice ?? 0;
}

export function currentStorageCost(w: WorldState, commodityId: Id): number {
  const c = w.commodities[commodityId];
  if (!c) return 0;
  return storageCostPerTick(c.storageC0, c.storageK, storageUtilization(w, commodityId));
}

export function freeStorage(w: WorldState, accountId: Id, commodityId: Id): number {
  const lease = w.accounts[accountId]?.storage[commodityId];
  return lease ? Math.max(0, lease.capacity - lease.inventory) : 0;
}

/** Per-tick physical flows (industry production/consumption) and storage fee charges. */
export function commodityTick(w: WorldState): void {
  for (const c of Object.values(w.commodities)) {
    const used = storageUsed(w, c.id);
    const room = Math.max(0, c.maxStorageCapacity - used);
    const net = c.productionPerTick - c.consumptionPerTick;
    // Production is shut in once tanks are physically full.
    const delta = net > 0 ? Math.min(net, room) : Math.max(net, -c.industryInventory);
    c.industryInventory += delta;
    const cost = currentStorageCost(w, c.id);
    c.lastStorageCost = cost;
    const sys = w.accounts[w.systemAccountId];
    for (const a of Object.values(w.accounts)) {
      const lease = a.storage[c.id];
      if (!lease || lease.inventory <= 0) continue;
      const fee = lease.inventory * cost;
      a.cash -= fee;
      a.stats.storageFeesPaid += fee;
      if (sys) sys.cash += fee;
    }
  }
}

/** Physically settle every future expiring at the current tick. */
export function settleExpiringFutures(w: WorldState): void {
  for (const inst of Object.values(w.instruments)) {
    if (inst.kind !== 'FUTURE' || inst.settled || inst.expiryTick > w.tick) continue;
    settleFuture(w, inst);
  }
}

export function settleFuture(w: WorldState, fut: FutureInstrument): void {
  const c = w.commodities[fut.commodityId];
  const book = w.books[fut.id];
  const finalPx = book?.lastPrice ?? fut.referencePrice;
  const penalty = c?.deliveryPenalty ?? 0;
  const sys = getAccount(w, w.systemAccountId);
  let penaltiesTotal = 0;
  let delivered = 0;
  for (const a of Object.values(w.accounts)) {
    const p = a.positions[fut.id];
    if (!p || p.qty === 0) continue;
    const units = Math.abs(p.qty) * fut.contractSize;
    const lease = (a.storage[fut.commodityId] ??= { commodityId: fut.commodityId, capacity: 0, inventory: 0 });
    let shortfall = 0;
    if (p.qty > 0) {
      const store = Math.min(units, Math.max(0, lease.capacity - lease.inventory));
      lease.inventory += store;
      delivered += store;
      shortfall = units - store;
      // Units nobody can store are dumped back to the industry (at the holder's cost).
      if (c) c.industryInventory += 0;
    } else {
      const give = Math.min(units, lease.inventory);
      lease.inventory -= give;
      shortfall = units - give;
    }
    if (shortfall > 0 && !a.unlimited) {
      const fee = shortfall * penalty;
      a.cash -= fee;
      sys.cash += fee;
      a.stats.deliveryPenaltiesPaid += fee;
      penaltiesTotal += fee;
      w.counters.deliveryPenalties += 1;
      emit(
        w,
        'DELIVERY_PENALTY',
        `${a.name} could not ${p.qty > 0 ? 'store' : 'deliver'} ${shortfall.toFixed(0)} ${c?.unit ?? 'units'} of ${fut.symbol}: penalty ${fee.toFixed(0)}`,
        { accountId: a.id, instrumentId: fut.id, shortfall, fee },
        'critical',
      );
    }
    if (lease.capacity === 0 && lease.inventory === 0) delete a.storage[fut.commodityId];
    p.realizedPnl += p.qty * (finalPx - p.avgCost) * fut.multiplier;
    delete a.positions[fut.id];
  }
  fut.settled = true;
  fut.delisted = true;
  fut.finalSettlementPrice = finalPx;
  if (book) {
    book.bids = [];
    book.asks = [];
    book.stops = [];
  }
  emit(
    w,
    'FUTURE_EXPIRY',
    `${fut.symbol} expired & physically settled at ${finalPx.toFixed(2)} (${delivered.toFixed(0)} delivered, penalties ${penaltiesTotal.toFixed(0)})`,
    { instrumentId: fut.id, finalPrice: finalPx, delivered, penalties: penaltiesTotal },
    finalPx < 0 ? 'critical' : 'info',
  );
}

export function leaseStorage(w: WorldState, accountId: Id, commodityId: Id, capacity: number): void {
  const c = w.commodities[commodityId];
  if (!c) throw new Error(`Unknown commodity ${commodityId}`);
  const a = getAccount(w, accountId);
  let leased = 0;
  for (const acct of Object.values(w.accounts)) leased += acct.storage[commodityId]?.capacity ?? 0;
  const free = Math.max(0, c.maxStorageCapacity - c.industryInventory - leased);
  const take = Math.min(capacity, free);
  const lease = (a.storage[commodityId] ??= { commodityId, capacity: 0, inventory: 0 });
  lease.capacity += take;
}

/** Inject physical units into an account's storage (scenario setup / production). */
export function addInventory(w: WorldState, accountId: Id, commodityId: Id, units: number): number {
  const lease = getAccount(w, accountId).storage[commodityId];
  if (!lease) return 0;
  const add = Math.max(-lease.inventory, Math.min(units, lease.capacity - lease.inventory));
  lease.inventory += add;
  return add;
}
