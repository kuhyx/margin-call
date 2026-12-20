/// 2020 Negative Oil. Lockdowns crush consumption while production keeps
/// flowing; Cushing storage approaches 99% utilization and the nonlinear
/// storage cost C0 + k/(1-u)^2 explodes. Retail ETF longs without tanks must
/// be flat before physical delivery, market makers withdraw bids before
/// expiry, storage operators bid only next - carry, and the front month trades
/// below $0.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

const String _us = 'US';

/// Real scale: Cushing holds ~76M bbl and dealers quote thousands of
/// contracts, so the player's \$2M is a few contracts in a deep book.
const double _k = 50;
const String _wti = 'WTI';
const String _front = 'FUT:CLK20';
const String _next = 'FUT:CLM20';

AgentState _hedger(
  String id,
  String accountId,
  String role,
  int flowPerTick,
  double clip,
) {
  return CommodityHedgerState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    role: role,
    commodityId: _wti,
    flowPerTick: flowPerTick,
    hedgeRatio: 0.8,
    clip: clip,
    carryMargin: 0.5,
  );
}

WorldState _build([int? seed]) {
  seed ??= 2020;
  final w = emptyWorld(
    scenarioId: 'negative-oil-2020',
    scenarioName: '2020 Negative Oil',
    startYear: 2020,
    seed: seed,
    durationTicks: 200,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(
      id: _us,
      name: 'United States',
      currency: 'USD',
      isNumeraire: true,
      gdp: 1000000000 * _k,
      inflation: 0.015,
      baseRate: 0.0025,
      outputGap: -0.05,
    ),
  );
  const capacity = 10000000.0 * _k;
  w.commodities[_wti] = CommodityState(
    id: _wti,
    name: 'WTI crude (Cushing)',
    unit: 'bbl',
    maxStorageCapacity: capacity,
    industryInventory: 8600000 * _k,
    productionPerTick: (12000 * _k).toInt(),
    consumptionPerTick: (11000 * _k).toInt(),
    storageC0: 0.0005,
    storageK: 0.00002,
    deliveryPenalty: 60,
    longRunPrice: 45,
    lastStorageCost: 0,
  );
  addFuture(
    w,
    id: _front,
    symbol: 'CLK20',
    commodityId: _wti,
    economyId: _us,
    expiryTick: 160,
    contractSize: 1000,
    price: 20,
  );
  addFuture(
    w,
    id: _next,
    symbol: 'CLM20',
    commodityId: _wti,
    economyId: _us,
    expiryTick: 400,
    contractSize: 1000,
    price: 25,
  );
  const margin = MarginPatch(
    initialRatio: 0.1,
    maintenanceRatio: 0.05,
    creditSpread: 0.02,
    borrowSpread: 0.01,
    lenderBankCompanyId: null,
  );

  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: _us,
    cash: 2000000,
    margin: margin,
  );

  // Futures market makers: no storage, so they withdraw long-adding bids near
  // expiry.
  final mm = addEntity(
    w,
    id: 'FCM',
    kind: 'AGENT',
    name: 'Futures market makers',
    economyId: _us,
    cash: 20000000 * _k,
    margin: margin,
  );
  addAgent(
    w,
    mmAgent('MM:FCM', mm, [
      quote(
        _front,
        sizePerLevel: 20 * _k,
        maxInventory: 400 * _k,
        halfSpreadBps: 25,
        levelStepBps: 60,
        inventorySkew: 0.05,
        anchor: 'FAIR',
        fairWeight: 0.05,
        withdrawBeforeExpiry: 24,
        minHalfSpread: 0.05,
      ),
      quote(
        _next,
        sizePerLevel: 20 * _k,
        maxInventory: 400 * _k,
        halfSpreadBps: 25,
        levelStepBps: 60,
        inventorySkew: 0.05,
        anchor: 'FAIR',
        fairWeight: 0.05,
        minHalfSpread: 0.05,
      ),
    ]),
  );

  // Retail oil ETF: long front month, no tanks, must roll/close before
  // delivery.
  final etf = addEntity(
    w,
    id: 'USO',
    kind: 'AGENT',
    name: 'Retail oil ETF',
    economyId: _us,
    cash: 10000000 * _k,
    margin: margin,
  );
  giveUnits(w, etf, _front, 2500 * _k, 20);
  addAgent(
    w,
    valueAgent('VF:USO', etf, [
      target(
        _front,
        model: 'FIXED',
        fixedValue: 30,
        beliefNoise: 0,
        maxPosition: 2500 * _k,
        minPosition: 2500 * _k,
        threshold: 0.5,
        clip: 400 * _k,
        aggressiveness: 0.3,
        closeBeforeExpiry: 12,
      ),
      target(
        _next,
        model: 'COMMODITY',
        beliefNoise: 0.02,
        maxPosition: 2500 * _k,
        minPosition: 0,
        threshold: 0.05,
        clip: 60 * _k,
      ),
    ]),
  );

  // Physical players.
  final prod = addEntity(
    w,
    id: 'SHALE',
    kind: 'AGENT',
    name: 'Shale producer',
    economyId: _us,
    cash: 5000000 * _k,
    margin: margin,
  );
  leaseStorage(w, prod, _wti, 400000 * _k);
  addAgent(
    w,
    _hedger('CH:SHALE', prod, 'PRODUCER', (1500 * _k).toInt(), 20 * _k),
  );
  final store = addEntity(
    w,
    id: 'TANKS',
    kind: 'AGENT',
    name: 'Cushing storage trader',
    economyId: _us,
    cash: 8000000 * _k,
    margin: margin,
  );
  leaseStorage(w, store, _wti, 400000 * _k);
  addAgent(w, _hedger('CH:TANKS', store, 'STORAGE', 0, 3 * _k));
  final refiner = addEntity(
    w,
    id: 'REFINER',
    kind: 'AGENT',
    name: 'Refiner',
    economyId: _us,
    cash: 5000000 * _k,
    margin: margin,
  );
  leaseStorage(w, refiner, _wti, 200000 * _k);
  addAgent(
    w,
    _hedger('CH:REFINER', refiner, 'CONSUMER', (300 * _k).toInt(), 10 * _k),
  );

  // Vulture desk with no tanks: taking delivery costs the $60/bbl penalty, so
  // a bid at -61 is the rational floor (it is paid more than the fine). It
  // caps the crash near -penalty, as on 20 April 2020 (-37.63).
  final vulture = addEntity(
    w,
    id: 'VULTURE',
    kind: 'AGENT',
    name: 'Vulture desk',
    economyId: _us,
    cash: 50000000 * _k,
    margin: margin,
  );
  submitOrder(
    w,
    LimitOrderRequest(
      accountId: vulture,
      instrumentId: _front,
      side: 'BUY',
      qty: 5000 * _k,
      price: -(w.commodities[_wti]!.deliveryPenalty + 1),
      tag: 'AGENT',
    ),
  );

  schedule(
    w,
    16,
    CommodityFlowsAction(commodityId: _wti, consumption: 4000 * _k),
    'Lockdowns: jet fuel and gasoline demand collapses',
  );
  schedule(w, 24, DemandShockAction(economyId: _us, value: -0.3));
  schedule(
    w,
    120,
    NewsAction(
      headline: 'Cushing tanks near tops; brokers bar retail from front month',
    ),
    'Cushing storage near tank tops',
  );
  return w;
}

final ScenarioDef negativeOil2020 = ScenarioDef(
  id: 'negative-oil-2020',
  name: '2020 Negative Oil',
  year: 2020,
  description:
      'Demand collapses, Cushing fills past 98% and the May WTI contract '
      'expires into full tanks. Longs without storage pay to get out: the '
      'front month settles below zero.',
  durationTicks: 200,
  objectives: [
    ScenarioObjective(
      id: 'negative',
      description: r'Front-month futures trade below $0',
      counter: 'negativePriceTrades',
      threshold: 0,
    ),
  ],
  build: _build,
);
