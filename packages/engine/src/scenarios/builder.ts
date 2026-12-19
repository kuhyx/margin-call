/**
 * Imperative world-construction helpers used by the declarative scenario
 * schema (schema.ts). Every helper creates plain-data state only.
 */
import { seedRng } from '../core/rng';
import type {
  AgentState,
  Company,
  Economy,
  FxRegimeState,
  FxSpotInstrument,
  FutureInstrument,
  Id,
  Instrument,
  Jurisdiction,
  MarginTerms,
  WorldState,
} from '../core/types';
import { createAccount } from '../core/world';
import { createBook } from '../market/orderbook';
import { createCompanyRecord } from '../corporate/companyFactory';

export const SCHEMA_VERSION = 1;
export const SYSTEM_ENTITY = 'ENT:SYSTEM';
export const SYSTEM_ACCOUNT = 'ACC:SYSTEM';

export function emptyWorld(o: { scenarioId: string; scenarioName: string; startYear: number; seed: number; durationTicks: number; numeraire: string }): WorldState {
  const w: WorldState = {
    schemaVersion: SCHEMA_VERSION,
    scenarioId: o.scenarioId,
    scenarioName: o.scenarioName,
    startYear: o.startYear,
    seed: o.seed,
    rng: seedRng(o.seed),
    tick: 0,
    seq: 0,
    durationTicks: o.durationTicks,
    numeraire: o.numeraire,
    playerEntityId: 'ENT:PLAYER',
    economies: {},
    instruments: {},
    books: {},
    options: {},
    vols: {},
    accounts: {},
    entities: {},
    companies: {},
    loans: {},
    cds: {},
    swaps: {},
    propertyMarkets: {},
    mortgagePools: {},
    commodities: {},
    agents: [],
    timeline: [],
    recentFills: [],
    candles: {},
    events: [],
    counters: {
      marginCalls: 0,
      forcedLiquidations: 0,
      forcedLiquidationNotional: 0,
      pegSnaps: 0,
      cdsPayouts: 0,
      cdsPayoutNotional: 0,
      bankruptcies: 0,
      bankRuns: 0,
      negativePriceTrades: 0,
      deliveryPenalties: 0,
      hedgeSharesBought: 0,
      ratingDowngrades: 0,
      mortgageDefaults: 0,
    },
    systemAccountId: SYSTEM_ACCOUNT,
    config: { borrowFeeDivisor: 240 * 8, equityRiskPremium: 0.05, maxEvents: 2000, maxCandles: 2400, maxRecentFills: 500, depositSpread: 0.01 },
  };
  w.entities[SYSTEM_ENTITY] = { id: SYSTEM_ENTITY, kind: 'SYSTEM', name: 'Market (dispersed investors)', accountId: SYSTEM_ACCOUNT, jurisdiction: 'OFFSHORE_HAVEN', companyId: null };
  createAccount(w, { id: SYSTEM_ACCOUNT, ownerId: SYSTEM_ENTITY, name: 'System', economyId: 'NUM', cash: 0, unlimited: true });
  return w;
}

export interface EconomyOpts {
  id: Id;
  name: string;
  currency: string;
  isNumeraire?: boolean;
  gdp?: number;
  inflation?: number;
  targetInflation?: number;
  neutralRate?: number;
  baseRate?: number;
  outputGap?: number;
  potentialGrowth?: number;
  rateSensitivity?: number;
  phillipsSlope?: number;
  rateSmoothing?: number;
  demandShock?: number;
  fx?: Omit<FxRegimeState, 'instrumentId' | 'initialReserves' | 'defenseTicks' | 'defenseAbandoned' | 'snapped' | 'snapTick'> & { symbol: string; pppFairValue: number; tickSize?: number };
}

export function addEconomy(w: WorldState, o: EconomyOpts): Economy {
  const cbEntity = `ENT:CB:${o.id}`;
  const cbAccount = `ACC:CB:${o.id}`;
  w.entities[cbEntity] = { id: cbEntity, kind: 'CENTRAL_BANK', name: `${o.name} Central Bank`, accountId: cbAccount, jurisdiction: 'ONSHORE_HIGH_TAX', companyId: null };
  createAccount(w, { id: cbAccount, ownerId: cbEntity, name: `${o.name} Central Bank`, economyId: o.id, cash: o.fx?.reserves ?? 0, unlimited: !o.fx });
  const gdp = o.gdp ?? 1_000_000;
  const gap = o.outputGap ?? 0;
  const base = o.baseRate ?? 0.04;
  const e: Economy = {
    id: o.id,
    name: o.name,
    currency: o.currency,
    isNumeraire: o.isNumeraire ?? false,
    gdp: gdp * (1 + gap),
    potentialGdp: gdp,
    potentialGrowth: o.potentialGrowth ?? 0.025,
    outputGap: gap,
    inflation: o.inflation ?? 0.02,
    targetInflation: o.targetInflation ?? 0.02,
    neutralRate: o.neutralRate ?? 0.015,
    baseRate: base,
    taylorRate: base,
    policyMode: 'TAYLOR',
    manualRate: base,
    rateFloor: 0,
    rateSmoothing: o.rateSmoothing ?? 0.1,
    demandShock: o.demandShock ?? 0,
    creditImpulse: 0,
    rateSensitivity: o.rateSensitivity ?? 0.5,
    phillipsSlope: o.phillipsSlope ?? 0.15,
    gapPersistence: 0.5,
    mortgageRate: base + 0.02,
    fx: null,
    centralBankAccountId: cbAccount,
    sovereignRating: 'AAA',
  };
  if (o.fx) {
    const { symbol, pppFairValue, tickSize, ...fx } = o.fx;
    const iid = `FX:${o.currency}`;
    const inst: FxSpotInstrument = {
      ...instBase(iid, 'FX_SPOT', symbol, `${o.currency}/${w.numeraire}`, o.id, tickSize ?? 0.0001, fx.pegRate),
      kind: 'FX_SPOT',
      shortable: true,
      borrowSpread: 0.01,
      maxShortInterest: 2,
      baseCurrency: o.currency,
      baseEconomyId: o.id,
      pppFairValue,
    };
    addInstrument(w, inst);
    e.fx = { ...fx, instrumentId: iid, initialReserves: fx.reserves, defenseTicks: 0, defenseAbandoned: false, snapped: false, snapTick: null };
  }
  w.economies[e.id] = e;
  return e;
}

export function instBase(id: Id, kind: Instrument['kind'], symbol: string, name: string, economyId: Id, tickSize: number, referencePrice: number) {
  return {
    id,
    kind,
    symbol,
    name,
    economyId,
    tickSize,
    multiplier: 1,
    listed: true,
    shortable: false,
    borrowSpread: 0.01,
    maxShortInterest: 0.5,
    shortInterest: 0,
    referencePrice,
    halted: false,
    delisted: false,
  };
}

export function addInstrument(w: WorldState, inst: Instrument): Instrument {
  w.instruments[inst.id] = inst;
  if (inst.listed) w.books[inst.id] = createBook(inst.id);
  return inst;
}

export function addEntity(
  w: WorldState,
  o: { id: Id; kind: 'PLAYER' | 'AGENT' | 'PUBLIC'; name: string; economyId: Id; cash: number; jurisdiction?: Jurisdiction; margin?: Partial<MarginTerms> },
): Id {
  const ent = `ENT:${o.id}`;
  const acc = `ACC:${o.id}`;
  w.entities[ent] = { id: ent, kind: o.kind, name: o.name, accountId: acc, jurisdiction: o.jurisdiction ?? 'ONSHORE_HIGH_TAX', companyId: null };
  createAccount(w, { id: acc, ownerId: ent, name: o.name, economyId: o.economyId, cash: o.cash, ...(o.margin ? { margin: { enabled: true, ...o.margin } } : {}) });
  if (o.kind === 'PLAYER') w.playerEntityId = ent;
  return acc;
}

export interface CompanyOpts {
  id: Id;
  name: string;
  ticker: string;
  kind?: Company['kind'];
  jurisdiction?: Jurisdiction;
  economyId: Id;
  shares: number;
  price: number;
  cash: number;
  listed?: boolean;
  floatShares?: number;
  maxShortInterest?: number;
  borrowSpread?: number;
  operatingAssets?: number;
  revenue?: number;
  ebitdaMargin?: number;
  revenueGrowth?: number;
  gdpBeta?: number;
  depreciationRate?: number;
  dividendPerShare?: number;
  rating?: Company['rating'];
  bank?: { deposits: number; wholesaleFunding?: number; minCapitalRatio?: number; runSpeed?: number };
  /** Shares held by the dispersed public float account. Defaults to all shares. */
  publicFloat?: number;
}

export function addCompany(w: WorldState, o: CompanyOpts): Company {
  const c = createCompanyRecord(w, {
    id: o.id,
    name: o.name,
    ticker: o.ticker,
    kind: o.kind ?? 'OPERATING',
    jurisdiction: o.jurisdiction ?? 'ONSHORE_HIGH_TAX',
    economyId: o.economyId,
    shares: o.shares,
    cash: o.cash,
    listed: o.listed ?? true,
    floatShares: o.floatShares ?? o.shares,
    referencePrice: o.price,
    ...(o.maxShortInterest !== undefined ? { maxShortInterest: o.maxShortInterest } : {}),
    ...(o.borrowSpread !== undefined ? { borrowSpread: o.borrowSpread } : {}),
  });
  c.operatingAssets = o.operatingAssets ?? 0;
  c.revenueRunRate = o.revenue ?? 0;
  c.ebitdaMargin = o.ebitdaMargin ?? 0.2;
  c.revenueGrowth = o.revenueGrowth ?? 0.02;
  c.gdpBeta = o.gdpBeta ?? 1;
  c.depreciationRate = o.depreciationRate ?? 0.05;
  c.dividendPerShare = o.dividendPerShare ?? 0;
  c.rating = o.rating ?? 'A';
  if (o.bank)
    c.bank = {
      deposits: o.bank.deposits,
      initialDeposits: o.bank.deposits,
      depositSpread: 0.01,
      minCapitalRatio: o.bank.minCapitalRatio ?? 0.04,
      confidence: 1,
      runSpeed: o.bank.runSpeed ?? 0.08,
      runActive: false,
      loanLosses: 0,
      wholesaleFunding: o.bank.wholesaleFunding ?? 0,
      callLoansFunded: 0,
    };
  const floatQty = o.publicFloat ?? o.shares;
  if (floatQty > 0) {
    const pub = addEntity(w, { id: `PUB:${o.ticker}`, kind: 'PUBLIC', name: `${o.ticker} public shareholders`, economyId: o.economyId, cash: 0 });
    w.accounts[pub]!.positions[c.equityId] = { qty: floatQty, avgCost: o.price, realizedPnl: 0 };
    c.publicFloatAccountId = pub;
  }
  return c;
}

export function giveUnits(w: WorldState, accountId: Id, instrumentId: Id, qty: number, price?: number): void {
  const inst = w.instruments[instrumentId]!;
  const acct = w.accounts[accountId]!;
  const px = price ?? inst.referencePrice;
  if (qty < 0) inst.shortInterest += -qty;
  acct.positions[instrumentId] = { qty, avgCost: px, realizedPnl: 0 };
}

export function addFuture(w: WorldState, o: { id: Id; symbol: string; commodityId: Id; economyId: Id; expiryTick: number; contractSize: number; price: number; tickSize?: number }): FutureInstrument {
  const f: FutureInstrument = {
    ...instBase(o.id, 'FUTURE', o.symbol, o.symbol, o.economyId, o.tickSize ?? 0.01, o.price),
    kind: 'FUTURE',
    multiplier: o.contractSize,
    shortable: true,
    // Futures have no borrow constraint. Finite (not Infinity) so saves round-trip through JSON.
    maxShortInterest: 1e12,
    commodityId: o.commodityId,
    expiryTick: o.expiryTick,
    contractSize: o.contractSize,
    settled: false,
    finalSettlementPrice: null,
  };
  addInstrument(w, f);
  return f;
}

export function addAgent(w: WorldState, a: AgentState): void {
  w.agents.push(a);
}
