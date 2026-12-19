/** Market, macro and instrument state types. See ../types.ts for the invariants. */
import type { RngState } from '../rng';

export type Id = string;
export type Side = 'BUY' | 'SELL';
export type Jurisdiction = 'ONSHORE_HIGH_TAX' | 'HOLDING_HAVEN' | 'OFFSHORE_HAVEN';
export type CurrencyRegime = 'FREE_FLOATING' | 'PEGGED' | 'CURRENCY_BOARD';
export const RATINGS = ['AAA', 'AA', 'A', 'BBB', 'BB', 'B', 'CCC', 'CC', 'C', 'D'] as const;
export type CreditRating = (typeof RATINGS)[number];

// ───────────────────────────── Order book ─────────────────────────────

export type OrderType = 'LIMIT' | 'MARKET' | 'STOP_LOSS' | 'ICEBERG';
export type OrderTag = 'PLAYER' | 'AGENT' | 'MM' | 'HEDGE' | 'LIQUIDATION' | 'PEG_DEFENSE' | 'CURRENCY_BOARD' | 'EXPIRY';

export interface RestingOrder {
  id: Id;
  accountId: Id;
  instrumentId: Id;
  side: Side;
  type: 'LIMIT' | 'ICEBERG';
  price: number;
  /** Remaining total quantity (visible + hidden). */
  qty: number;
  /** Currently displayed quantity (== qty for plain LIMIT orders). */
  visibleQty: number;
  /** Iceberg clip size. */
  displaySize: number;
  originalQty: number;
  filledQty: number;
  /** Time-priority sequence; icebergs get a fresh seq on every refill. */
  seq: number;
  tick: number;
  tag: OrderTag;
}

export interface PriceLevel {
  price: number;
  orders: RestingOrder[];
}

export interface StopOrder {
  id: Id;
  accountId: Id;
  instrumentId: Id;
  side: Side;
  stopPrice: number;
  qty: number;
  /** If set the triggered order becomes a LIMIT at this price, otherwise MARKET. */
  limitPrice: number | null;
  seq: number;
  tick: number;
  tag: OrderTag;
}

export interface OrderBookState {
  instrumentId: Id;
  /** Sorted best-first: bids descending, asks ascending. */
  bids: PriceLevel[];
  asks: PriceLevel[];
  stops: StopOrder[];
  lastPrice: number | null;
  lastTradeTick: number;
  dayOpen: number | null;
  dayHigh: number | null;
  dayLow: number | null;
  dayVolume: number;
  totalVolume: number;
}

export interface Fill {
  seq: number;
  tick: number;
  instrumentId: Id;
  price: number;
  qty: number;
  buyAccountId: Id;
  sellAccountId: Id;
  buyOrderId: Id;
  sellOrderId: Id;
  aggressor: Side;
  buyTag: OrderTag;
  sellTag: OrderTag;
}

export interface Candle {
  tick: number;
  open: number;
  high: number;
  low: number;
  close: number;
  volume: number;
}

// ───────────────────────────── Macro ─────────────────────────────

export type PolicyMode = 'TAYLOR' | 'PEG_DEFENSE' | 'MANUAL';

export interface FxRegimeState {
  /** FX_SPOT instrument quoting this currency in the numeraire. */
  instrumentId: Id;
  regime: CurrencyRegime;
  /** Central parity (numeraire per unit of local currency). */
  pegRate: number;
  /** Lowest price the central bank defends (PEGGED). */
  floorPrice: number;
  /** Highest price defended (board/peg sells local currency here). */
  ceilingPrice: number;
  /** Foreign reserves held by the central bank, in numeraire. Mirrors CB account cash. */
  reserves: number;
  initialReserves: number;
  /** Local base money (used for currency-board backing & shortable supply). */
  m0Supply: number;
  /** Reserve fraction below which the CB starts hiking defensively. */
  defenseTriggerReserveFraction: number;
  /** Absolute policy rate used while defending. */
  defenseRate: number;
  /** CB abandons the hike once output gap falls below this (political pain). */
  painThresholdOutputGap: number;
  /** Max consecutive ticks the CB tolerates extreme rates. */
  maxDefenseTicks: number;
  defenseTicks: number;
  defenseAbandoned: boolean;
  snapped: boolean;
  snapTick: number | null;
  /** Clip size of each standing defense order (numeraire notional). */
  defenseClipNotional: number;
}

export interface Economy {
  id: Id;
  name: string;
  currency: string;
  isNumeraire: boolean;
  gdp: number;
  potentialGdp: number;
  /** Annual potential growth rate. */
  potentialGrowth: number;
  /** (gdp - potential) / potential. */
  outputGap: number;
  /** Annualized inflation, decimal. */
  inflation: number;
  targetInflation: number;
  neutralRate: number;
  baseRate: number;
  /** Rate the Taylor rule *would* set (for HUD/diagnostics even when overridden). */
  taylorRate: number;
  policyMode: PolicyMode;
  manualRate: number;
  rateFloor: number;
  /** Fraction of the gap to the target rate closed per day. */
  rateSmoothing: number;
  /** Exogenous annualized demand impulse (scenario shocks). */
  demandShock: number;
  /** Endogenous credit/wealth impulse from defaults & bank failures; decays. */
  creditImpulse: number;
  /** IS-curve sensitivity of output gap to the real-rate gap. */
  rateSensitivity: number;
  /** Phillips-curve slope. */
  phillipsSlope: number;
  /** Per-year decay of the output gap toward 0. */
  gapPersistence: number;
  /** Average variable mortgage rate (diagnostic). */
  mortgageRate: number;
  fx: FxRegimeState | null;
  centralBankAccountId: Id;
  sovereignRating: CreditRating;
}

// ───────────────────────────── Instruments ─────────────────────────────

export type InstrumentKind = 'EQUITY' | 'PREFERRED' | 'BOND' | 'FUTURE' | 'FX_SPOT' | 'MBS' | 'ETF';

export interface InstrumentBase {
  id: Id;
  kind: InstrumentKind;
  symbol: string;
  name: string;
  economyId: Id;
  tickSize: number;
  /** Cash value of one unit move per unit of quantity (futures contract size etc). */
  multiplier: number;
  /** Has a limit order book. Unlisted equity (private shells) does not. */
  listed: boolean;
  shortable: boolean;
  /** Spread over base rate charged on borrowed units (annual). */
  borrowSpread: number;
  /** Cap on total short interest as a multiple of supply (e.g. 1.4 = 140% of float). */
  maxShortInterest: number;
  /** Aggregate borrowed units across all accounts (maintained by settlement). */
  shortInterest: number;
  /** Price used before the first trade. */
  referencePrice: number;
  halted: boolean;
  delisted: boolean;
}

export interface EquityInstrument extends InstrumentBase {
  kind: 'EQUITY';
  companyId: Id;
  sharesOutstanding: number;
  /** Free float used for short-interest %. */
  floatShares: number;
}

export interface PreferredInstrument extends InstrumentBase {
  kind: 'PREFERRED';
  companyId: Id;
  sharesOutstanding: number;
  par: number;
  /** Fixed annual dividend per share. */
  fixedDividend: number;
  voting: false;
  convertible: { commonPerPreferred: number } | null;
  cumulativeArrears: number;
}

export type Seniority = 'SECURED' | 'SENIOR' | 'SUBORDINATED';

export interface Covenants {
  maxDebtToEbitda: number | null;
  minInterestCoverage: number | null;
}

export interface BondInstrument extends InstrumentBase {
  kind: 'BOND';
  /** Corporate issuer, or null for a sovereign bond (issuer = economy). */
  issuerCompanyId: Id | null;
  issuerAccountId: Id;
  face: number;
  couponRate: number;
  issueTick: number;
  maturityTick: number;
  unitsOutstanding: number;
  seniority: Seniority;
  covenants: Covenants;
  rating: CreditRating;
  defaulted: boolean;
  recoveryRate: number | null;
}

export interface FutureInstrument extends InstrumentBase {
  kind: 'FUTURE';
  commodityId: Id;
  expiryTick: number;
  /** Units of the physical commodity per contract (== multiplier). */
  contractSize: number;
  settled: boolean;
  finalSettlementPrice: number | null;
}

export interface FxSpotInstrument extends InstrumentBase {
  kind: 'FX_SPOT';
  /** The currency being priced; quote currency is always the numeraire. */
  baseCurrency: string;
  baseEconomyId: Id;
  /** Purchasing-power-parity fair value used by fundamental agents. */
  pppFairValue: number;
}

export interface MbsInstrument extends InstrumentBase {
  kind: 'MBS';
  poolId: Id;
  /** Loss attachment / detachment points of this tranche, as fraction of pool. */
  attachment: number;
  detachment: number;
  unitsOutstanding: number;
  /** Original face per unit. */
  faceAtIssue: number;
  /** Current face per unit after amortization & writedowns. */
  currentFace: number;
  couponSpread: number;
  rating: CreditRating;
  initialRating: CreditRating;
}

export interface EtfInstrument extends InstrumentBase {
  kind: 'ETF';
  basket: Array<{ instrumentId: Id; qtyPerUnit: number }>;
  unitsOutstanding: number;
  sponsorAccountId: Id;
  creationUnit: number;
  creationFeeBps: number;
}

export type Instrument =
  | EquityInstrument
  | PreferredInstrument
  | BondInstrument
  | FutureInstrument
  | FxSpotInstrument
  | MbsInstrument
  | EtfInstrument;

// ───────────────────────────── Options ─────────────────────────────

export type OptionType = 'CALL' | 'PUT';

export interface OptionSeries {
  id: Id;
  underlyingId: Id;
  type: OptionType;
  strike: number;
  expiryTick: number;
  multiplier: number;
  openInterest: number;
  expired: boolean;
}

export interface VolState {
  underlyingId: Id;
  baseVol: number;
  /** Implied-vol bump per contract of dealer net short open interest. */
  volPerContract: number;
  maxVol: number;
  /** Half-spread in vol points quoted by the dealer. */
  halfSpreadVol: number;
  /** Rolling realized vol estimate (annualized). */
  realizedVol: number;
}

export interface Greeks {
  price: number;
  delta: number;
  gamma: number;
  theta: number;
  vega: number;
  rho: number;
}

