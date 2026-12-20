/**
 * 2020 Negative Oil. Lockdowns crush consumption while production keeps
 * flowing; Cushing storage approaches 99% utilization and the nonlinear
 * storage cost C0 + k/(1−u)^2 explodes. Retail ETF longs without tanks must be
 * flat before physical delivery, market makers withdraw bids before expiry,
 * storage operators bid only next − carry, and the front month trades below $0.
 */
import { leaseStorage } from '../../instruments/commodityMath';
import { submitOrder } from '../../market/exchange';
import { addAgent, addEconomy, addEntity, addFuture, emptyWorld, giveUnits } from '../builder';
import { mmAgent, quote, schedule, target, valueAgent, type ScenarioDef } from '../schema';
import type { AgentState } from '../../core/types';

const US = 'US';
/** Real scale: Cushing holds ~76M bbl and dealers quote thousands of
 *  contracts, so the player's $2M is a few contracts in a deep book. */
const K = 50;
const WTI = 'WTI';
const FRONT = 'FUT:CLK20';
const NEXT = 'FUT:CLM20';

function hedger(id: string, accountId: string, role: 'PRODUCER' | 'STORAGE' | 'CONSUMER', flowPerTick: number, clip: number): AgentState {
  return { id, kind: 'CommercialCommodityHedger', name: id, accountId, active: true, role, commodityId: WTI, flowPerTick, hedgeRatio: 0.8, clip, carryMargin: 0.5 };
}

export const negativeOil2020: ScenarioDef = {
  id: 'negative-oil-2020',
  name: '2020 Negative Oil',
  year: 2020,
  description:
    'Demand collapses, Cushing fills past 98% and the May WTI contract expires into full tanks. Longs without storage pay to get out: the front month settles below zero.',
  durationTicks: 200,
  objectives: [
    { id: 'negative', description: 'Front-month futures trade below $0', counter: 'negativePriceTrades', threshold: 0 },
  ],
  build(seed = 2020) {
    const w = emptyWorld({ scenarioId: 'negative-oil-2020', scenarioName: '2020 Negative Oil', startYear: 2020, seed, durationTicks: 200, numeraire: 'USD' });
    addEconomy(w, { id: US, name: 'United States', currency: 'USD', isNumeraire: true, gdp: 1_000_000_000 * K, inflation: 0.015, baseRate: 0.0025, outputGap: -0.05 });
    const capacity = 10_000_000 * K;
    w.commodities[WTI] = {
      id: WTI,
      name: 'WTI crude (Cushing)',
      unit: 'bbl',
      maxStorageCapacity: capacity,
      industryInventory: 8_600_000 * K,
      productionPerTick: 12_000 * K,
      consumptionPerTick: 11_000 * K,
      storageC0: 0.0005,
      storageK: 0.00002,
      deliveryPenalty: 60,
      longRunPrice: 45,
      lastStorageCost: 0,
    };
    addFuture(w, { id: FRONT, symbol: 'CLK20', commodityId: WTI, economyId: US, expiryTick: 160, contractSize: 1000, price: 20 });
    addFuture(w, { id: NEXT, symbol: 'CLM20', commodityId: WTI, economyId: US, expiryTick: 400, contractSize: 1000, price: 25 });
    const margin = { initialRatio: 0.1, maintenanceRatio: 0.05, creditSpread: 0.02, borrowSpread: 0.01, lenderBankCompanyId: null };

    addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'You', economyId: US, cash: 2_000_000, margin });

    // Futures market makers: no storage, so they withdraw long-adding bids near expiry.
    const mm = addEntity(w, { id: 'FCM', kind: 'AGENT', name: 'Futures market makers', economyId: US, cash: 20_000_000 * K, margin });
    addAgent(w, mmAgent('MM:FCM', mm, [
      quote(FRONT, { sizePerLevel: 20 * K, maxInventory: 400 * K, halfSpreadBps: 25, levelStepBps: 60, inventorySkew: 0.05, anchor: 'FAIR', fairWeight: 0.05, withdrawBeforeExpiry: 24, minHalfSpread: 0.05 }),
      quote(NEXT, { sizePerLevel: 20 * K, maxInventory: 400 * K, halfSpreadBps: 25, levelStepBps: 60, inventorySkew: 0.05, anchor: 'FAIR', fairWeight: 0.05, minHalfSpread: 0.05 }),
    ]));

    // Retail oil ETF: long front month, no tanks, must roll/close before delivery.
    const etf = addEntity(w, { id: 'USO', kind: 'AGENT', name: 'Retail oil ETF', economyId: US, cash: 10_000_000 * K, margin });
    giveUnits(w, etf, FRONT, 2500 * K, 20);
    addAgent(w, valueAgent('VF:USO', etf, [
      target(FRONT, { model: 'FIXED', fixedValue: 30, beliefNoise: 0, maxPosition: 2500 * K, minPosition: 2500 * K, threshold: 0.5, clip: 400 * K, aggressiveness: 0.3, closeBeforeExpiry: 12 }),
      target(NEXT, { model: 'COMMODITY', beliefNoise: 0.02, maxPosition: 2500 * K, minPosition: 0, threshold: 0.05, clip: 60 * K }),
    ]));

    // Physical players.
    const prod = addEntity(w, { id: 'SHALE', kind: 'AGENT', name: 'Shale producer', economyId: US, cash: 5_000_000 * K, margin });
    leaseStorage(w, prod, WTI, 400_000 * K);
    addAgent(w, hedger('CH:SHALE', prod, 'PRODUCER', 1500 * K, 20 * K));
    const store = addEntity(w, { id: 'TANKS', kind: 'AGENT', name: 'Cushing storage trader', economyId: US, cash: 8_000_000 * K, margin });
    leaseStorage(w, store, WTI, 400_000 * K);
    addAgent(w, hedger('CH:TANKS', store, 'STORAGE', 0, 3 * K));
    const refiner = addEntity(w, { id: 'REFINER', kind: 'AGENT', name: 'Refiner', economyId: US, cash: 5_000_000 * K, margin });
    leaseStorage(w, refiner, WTI, 200_000 * K);
    addAgent(w, hedger('CH:REFINER', refiner, 'CONSUMER', 300 * K, 10 * K));

    // Vulture desk with no tanks: taking delivery costs the $60/bbl penalty, so a
    // bid at -61 is the rational floor (it is paid more than the fine). It caps
    // the crash near -penalty, as on 20 April 2020 (-37.63).
    const vulture = addEntity(w, { id: 'VULTURE', kind: 'AGENT', name: 'Vulture desk', economyId: US, cash: 50_000_000 * K, margin });
    submitOrder(w, { type: 'LIMIT', accountId: vulture, instrumentId: FRONT, side: 'BUY', qty: 5000 * K, price: -(w.commodities[WTI]!.deliveryPenalty + 1), tag: 'AGENT' });

    schedule(w, 16, { type: 'COMMODITY_FLOWS', commodityId: WTI, consumption: 4_000 * K }, 'Lockdowns: jet fuel and gasoline demand collapses');
    schedule(w, 24, { type: 'DEMAND_SHOCK', economyId: US, value: -0.3 });
    schedule(w, 120, { type: 'NEWS', headline: 'Cushing tanks near tops; brokers bar retail from front month' }, 'Cushing storage near tank tops');
    return w;
  },
};
