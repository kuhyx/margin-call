/** Declarative scenario definition + agent factories shared by presets and the Scenario Editor. */
import type { Id, MarketMakerQuote, TimelineAction, ValueTarget, WorldCounters, WorldState, AgentState } from '../core/types';

export interface ScenarioObjective {
  id: string;
  description: string;
  /** Counter that must become > threshold for the crisis to have "happened". */
  counter: keyof WorldCounters;
  threshold: number;
}

export interface ScenarioDef {
  id: string;
  name: string;
  year: number;
  description: string;
  durationTicks: number;
  objectives: ScenarioObjective[];
  build(seed?: number): WorldState;
}

export function crisisReached(w: WorldState, def: ScenarioDef): Record<string, boolean> {
  const out: Record<string, boolean> = {};
  for (const o of def.objectives) out[o.id] = w.counters[o.counter] > o.threshold;
  return out;
}

export function schedule(w: WorldState, tick: number, action: TimelineAction, headline: string | null = null): void {
  w.timeline.push({ tick, action, headline, fired: false });
}

export function quote(instrumentId: Id, o: Partial<MarketMakerQuote> = {}): MarketMakerQuote {
  return {
    instrumentId,
    levels: 5,
    sizePerLevel: 100,
    halfSpreadBps: 20,
    levelStepBps: 30,
    maxInventory: 5000,
    inventorySkew: 0.02,
    targetInventory: null,
    anchor: 'LAST',
    fairWeight: 0,
    withdrawBeforeExpiry: 0,
    minHalfSpread: 0,
    ...o,
  };
}

export function mmAgent(id: Id, accountId: Id, quotes: MarketMakerQuote[]): AgentState {
  return { id, kind: 'MarketMaker', name: id, accountId, active: true, quotes, etfArb: [] };
}

export function target(instrumentId: Id, o: Partial<ValueTarget> = {}): ValueTarget {
  return {
    instrumentId,
    model: 'EARNINGS',
    fixedValue: 0,
    beliefNoise: 0.05,
    maxPosition: 1000,
    minPosition: 0,
    threshold: 0.05,
    aggressiveness: 0.2,
    clip: 100,
    closeBeforeExpiry: 0,
    ...o,
  };
}

export function valueAgent(id: Id, accountId: Id, targets: ValueTarget[]): AgentState {
  return { id, kind: 'FundamentalValueFund', name: id, accountId, active: true, targets, beliefs: {}, cdsStrategy: [] };
}

export function momentumAgent(id: Id, accountId: Id, instrumentIds: Id[], o: Partial<Extract<AgentState, { kind: 'MomentumChaser' }>> = {}): AgentState {
  return {
    id,
    kind: 'MomentumChaser',
    name: id,
    accountId,
    active: true,
    instrumentIds,
    lookbackTicks: 16,
    entryThreshold: 0.02,
    clip: 50,
    maxPosition: 2000,
    hype: 0,
    hypeDecayPerDay: 0.05,
    trailingStop: 0.15,
    allowShort: false,
    callBuying: null,
    peakPrice: {},
    ...o,
  };
}

export function noiseAgent(id: Id, accountId: Id, instrumentIds: Id[], o: { orderProbability?: number; clip?: number; maxDeviation?: number } = {}): AgentState {
  return { id, kind: 'NoiseTrader', name: id, accountId, active: true, instrumentIds, orderProbability: o.orderProbability ?? 0.5, clip: o.clip ?? 100, maxDeviation: o.maxDeviation ?? 1000, baseline: {} };
}

export function hedgerAgent(id: Id, accountId: Id, underlyingIds: Id[], maxOrderPerTick = 5000): AgentState {
  return { id, kind: 'OptionsDeltaHedger', name: id, accountId, active: true, underlyingIds, rebalanceThreshold: 10, maxOrderPerTick, lastNetDelta: {}, hedgeVolumeBought: 0, hedgeVolumeSold: 0 };
}

export function bankAgent(id: Id, accountId: Id, companyId: Id, o: { callLoansBelowConfidence?: number; calledMaintenanceRatio?: number; fireSaleClip?: number } = {}): AgentState {
  return {
    id,
    kind: 'CommercialBankAI',
    name: id,
    accountId,
    active: true,
    companyId,
    callLoansBelowConfidence: o.callLoansBelowConfidence ?? 0.7,
    calledMaintenanceRatio: o.calledMaintenanceRatio ?? 0.3,
    loansCalled: false,
    fireSaleClip: o.fireSaleClip ?? 500,
  };
}

export function cbDeskAgent(economyId: Id): AgentState {
  return { id: `CBDESK:${economyId}`, kind: 'CentralBankDesk', name: `${economyId} FX desk`, accountId: `ACC:CB:${economyId}`, active: true, economyId };
}
