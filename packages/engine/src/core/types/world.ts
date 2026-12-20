/** Agent, event, timeline and top-level WorldState types. */
import type { Id, Jurisdiction, CreditRating, Covenants, Seniority, Instrument, OrderBookState, OptionSeries, VolState, Economy, Fill, Candle, PolicyMode } from './market';
import type { Account, Entity, Company, Loan, CdsContract, SwapContract, PropertyMarket, MortgagePool, CommodityState } from './entities';
import type { RngState } from '../rng';

// ───────────────────────────── Agents ─────────────────────────────

export type AgentKind =
  | 'MarketMaker'
  | 'OptionsDeltaHedger'
  | 'FundamentalValueFund'
  | 'MomentumChaser'
  | 'NoiseTrader'
  | 'CommercialCommodityHedger'
  | 'CommercialBankAI'
  | 'CentralBankDesk';

export interface AgentBase {
  id: Id;
  kind: AgentKind;
  name: string;
  accountId: Id;
  active: boolean;
}

export interface MarketMakerQuote {
  instrumentId: Id;
  levels: number;
  sizePerLevel: number;
  halfSpreadBps: number;
  levelStepBps: number;
  /** Absolute inventory at which the MM stops quoting the adding side. */
  maxInventory: number;
  /** Fraction of price the mid is shifted at max inventory. */
  inventorySkew: number;
  /** Inventory the MM is neutral at (no skew); null = what it holds when it
   *  first quotes, so a dealer seeded with stock does not lean on the price. */
  targetInventory: number | null;
  anchor: 'LAST' | 'FAIR' | 'NAV';
  /** Blend of fair value into the reference price each tick (0..1). */
  fairWeight: number;
  /** Stop quoting (or only reduce) this many ticks before a future expires. */
  withdrawBeforeExpiry: number;
  /** Minimum absolute half spread (for instruments trading near/below zero). */
  minHalfSpread: number;
}

export interface MarketMakerState extends AgentBase {
  kind: 'MarketMaker';
  quotes: MarketMakerQuote[];
  /** ETF creation/redemption arbitrage. */
  etfArb: Array<{ etfId: Id; thresholdBps: number; maxUnitsPerTick: number }>;
}

export interface OptionsDeltaHedgerState extends AgentBase {
  kind: 'OptionsDeltaHedger';
  underlyingIds: Id[];
  /** Re-hedge when |target - held| exceeds this many shares. */
  rebalanceThreshold: number;
  /** Max shares per hedge order per tick (liquidity awareness). */
  maxOrderPerTick: number;
  lastNetDelta: Record<Id, number>;
  hedgeVolumeBought: number;
  hedgeVolumeSold: number;
}

export type ValuationModel = 'EARNINGS' | 'BOND' | 'FX_PPP' | 'COMMODITY' | 'MBS' | 'FIXED';

export interface ValueTarget {
  instrumentId: Id;
  model: ValuationModel;
  fixedValue: number;
  /** Multiplicative belief noise (std-dev), resampled quarterly. */
  beliefNoise: number;
  maxPosition: number;
  minPosition: number;
  /** Mispricing (fraction) needed before trading. */
  threshold: number;
  /** Fraction of the gap to target position traded per tick. */
  aggressiveness: number;
  /** Max units per order. */
  clip: number;
  /** Close out before futures expiry (no storage). */
  closeBeforeExpiry: number;
}

export interface FundamentalValueFundState extends AgentBase {
  kind: 'FundamentalValueFund';
  targets: ValueTarget[];
  beliefs: Record<Id, number>;
  /** Buy naked CDS protection when reference rating falls to/below trigger. */
  cdsStrategy: Array<{ referenceCompanyId: Id; notional: number; maxSpreadBps: number; bought: boolean }>;
}

export interface MomentumChaserState extends AgentBase {
  kind: 'MomentumChaser';
  instrumentIds: Id[];
  lookbackTicks: number;
  entryThreshold: number;
  clip: number;
  maxPosition: number;
  /** 0..1 crowd attention; scenarios can spike it (news/hype). */
  hype: number;
  hypeDecayPerDay: number;
  /** Fraction below peak that triggers a panic stop-loss sale. */
  trailingStop: number;
  allowShort: boolean;
  callBuying: { moneyness: number; expiryOffsetTicks: number; contractsPerTick: number; maxContracts: number } | null;
  peakPrice: Record<Id, number>;
}

/** Everyday flow (index funds, savers, people selling to pay bills): small
 *  random buys and sells that do not depend on price, so a quiet market still
 *  trades. It leans back toward its starting holding, so it moves no price on
 *  balance. */
export interface NoiseTraderState extends AgentBase {
  kind: 'NoiseTrader';
  instrumentIds: Id[];
  /** Chance per tick of one order in each instrument. */
  orderProbability: number;
  /** Mean order size; each order is clip * U(0.5, 1.5). */
  clip: number;
  /** How far the holding may drift from where it started, either way. */
  maxDeviation: number;
  /** Holding at the first step (the level it leans back to). */
  baseline: Record<Id, number>;
}

export interface CommodityHedgerState extends AgentBase {
  kind: 'CommercialCommodityHedger';
  role: 'PRODUCER' | 'STORAGE' | 'CONSUMER';
  commodityId: Id;
  /** Units per tick the agent produces into (PRODUCER) or draws from (CONSUMER) its storage. */
  flowPerTick: number;
  hedgeRatio: number;
  clip: number;
  /** Margin over carry the storage trader demands. */
  carryMargin: number;
}

export interface CommercialBankAIState extends AgentBase {
  kind: 'CommercialBankAI';
  companyId: Id;
  /** Raise client maintenance requirements (call loans) when confidence drops below this. */
  callLoansBelowConfidence: number;
  calledMaintenanceRatio: number;
  loansCalled: boolean;
  /** Securities the bank may dump to meet withdrawals. */
  fireSaleClip: number;
}

export interface CentralBankDeskState extends AgentBase {
  kind: 'CentralBankDesk';
  economyId: Id;
}

export type AgentState =
  | MarketMakerState
  | OptionsDeltaHedgerState
  | FundamentalValueFundState
  | MomentumChaserState
  | NoiseTraderState
  | CommodityHedgerState
  | CommercialBankAIState
  | CentralBankDeskState;

// ───────────────────────────── Events / news ─────────────────────────────

export type SimEventType =
  | 'MARGIN_CALL'
  | 'FORCED_LIQUIDATION'
  | 'ACCOUNT_BANKRUPT'
  | 'PEG_DEFENSE_HIKE'
  | 'PEG_DEFENSE_ABANDONED'
  | 'PEG_SNAP'
  | 'RATE_DECISION'
  | 'RATING_CHANGE'
  | 'COVENANT_BREACH'
  | 'BANKRUPTCY'
  | 'CDS_PAYOUT'
  | 'BANK_RUN'
  | 'LOANS_CALLED'
  | 'FUTURE_EXPIRY'
  | 'DELIVERY_PENALTY'
  | 'NEGATIVE_PRICE'
  | 'OPTION_EXPIRY'
  | 'GAMMA_SQUEEZE'
  | 'TENDER_OFFER'
  | 'CONTROL_CHANGE'
  | 'MERGER'
  | 'DIVIDEND'
  | 'QUARTERLY_REPORT'
  | 'SCENARIO'
  | 'TAX'
  | 'ETF_CREATION'
  | 'ETF_REDEMPTION'
  | 'MORTGAGE_DEFAULTS'
  | 'INFO';

export interface SimEvent {
  seq: number;
  tick: number;
  type: SimEventType;
  severity: 'info' | 'warn' | 'critical';
  headline: string;
  data: Record<string, number | string | boolean | null>;
}

/** Declarative scripted shock applied at a given tick (scenario timeline). */
export type TimelineAction =
  | { type: 'DEMAND_SHOCK'; economyId: Id; value: number }
  | { type: 'SET_POLICY'; economyId: Id; mode: PolicyMode; rate?: number }
  | { type: 'HYPE'; agentIds: Id[]; value: number }
  | { type: 'COMMODITY_FLOWS'; commodityId: Id; production?: number; consumption?: number }
  | { type: 'REVENUE_SHOCK'; companyIds: Id[]; factor: number }
  | { type: 'PROPERTY_SHOCK'; economyId: Id; momentum: number }
  | { type: 'MARGIN_TERMS'; accountIds: Id[]; maintenanceRatio: number }
  | { type: 'NEWS'; headline: string };

export interface TimelineEvent {
  tick: number;
  action: TimelineAction;
  headline: string | null;
  fired: boolean;
}

export interface WorldCounters {
  marginCalls: number;
  forcedLiquidations: number;
  forcedLiquidationNotional: number;
  pegSnaps: number;
  cdsPayouts: number;
  cdsPayoutNotional: number;
  bankruptcies: number;
  bankRuns: number;
  negativePriceTrades: number;
  deliveryPenalties: number;
  hedgeSharesBought: number;
  ratingDowngrades: number;
  mortgageDefaults: number;
}

export interface WorldState {
  schemaVersion: number;
  scenarioId: string;
  scenarioName: string;
  startYear: number;
  seed: number;
  rng: RngState;
  tick: number;
  /** Monotonic counter for ids and time-priority sequencing. */
  seq: number;
  durationTicks: number;
  numeraire: string;
  playerEntityId: Id;
  economies: Record<Id, Economy>;
  instruments: Record<Id, Instrument>;
  books: Record<Id, OrderBookState>;
  options: Record<Id, OptionSeries>;
  vols: Record<Id, VolState>;
  accounts: Record<Id, Account>;
  entities: Record<Id, Entity>;
  companies: Record<Id, Company>;
  loans: Record<Id, Loan>;
  cds: Record<Id, CdsContract>;
  swaps: Record<Id, SwapContract>;
  propertyMarkets: Record<Id, PropertyMarket>;
  mortgagePools: Record<Id, MortgagePool>;
  commodities: Record<Id, CommodityState>;
  agents: AgentState[];
  timeline: TimelineEvent[];
  /** Ring buffer of recent fills (GUI tape). */
  recentFills: Fill[];
  /** Hourly candles per instrument (capped). */
  candles: Record<Id, Candle[]>;
  events: SimEvent[];
  counters: WorldCounters;
  /** Account that absorbs penalties/fees and supplies exogenous flows. */
  systemAccountId: Id;
  config: WorldConfig;
}

export interface WorldConfig {
  /** Ticks/yr divisor for borrow fees per the spec's `/(240*8)` formula. */
  borrowFeeDivisor: number;
  equityRiskPremium: number;
  maxEvents: number;
  maxCandles: number;
  maxRecentFills: number;
  /** Spread under base rate paid on positive cash. */
  depositSpread: number;
}
