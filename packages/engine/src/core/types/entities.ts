/** Account, corporate, credit, real-estate and commodity state types. */
import type { Id, Jurisdiction, CreditRating, Covenants, Seniority } from './market';
// ───────────────────────────── Accounts ─────────────────────────────

export interface Position {
  qty: number;
  avgCost: number;
  realizedPnl: number;
}

export interface OptionPosition {
  seriesId: Id;
  qty: number;
  avgPremium: number;
}

export interface StorageLease {
  commodityId: Id;
  capacity: number;
  inventory: number;
}

export interface MarginTerms {
  enabled: boolean;
  /** Required equity/assets at order entry (0.1 = 10:1 leverage). */
  initialRatio: number;
  /** Margin_Ratio below which forced liquidation fires. */
  maintenanceRatio: number;
  /** Spread over base rate on negative cash (margin loan). */
  creditSpread: number;
  /** Spread over base rate on borrowed securities/currency. */
  borrowSpread: number;
  /** Bank funding this account's margin loan (call money). */
  lenderBankCompanyId: Id | null;
}

export interface AccountStats {
  marginCalls: number;
  forcedLiquidationQty: number;
  forcedLiquidationNotional: number;
  borrowFeesPaid: number;
  interestPaid: number;
  interestEarned: number;
  taxesPaid: number;
  dividendsReceived: number;
  realizedGainsYtd: number;
  deliveryPenaltiesPaid: number;
  storageFeesPaid: number;
  cdsPayoutsReceived: number;
  peakEquity: number;
}

export interface Account {
  id: Id;
  ownerId: Id;
  name: string;
  economyId: Id;
  cash: number;
  positions: Record<Id, Position>;
  options: Record<Id, OptionPosition>;
  storage: Record<Id, StorageLease>;
  /** Property units held, keyed by economy (each unit is worth the price index). */
  properties: Record<Id, number>;
  margin: MarginTerms;
  status: 'ACTIVE' | 'LIQUIDATING' | 'BANKRUPT';
  /** Accounts with no external funding constraint (central banks, exchange sink). */
  unlimited: boolean;
  stats: AccountStats;
}

export type EntityKind = 'PLAYER' | 'COMPANY' | 'AGENT' | 'CENTRAL_BANK' | 'PUBLIC' | 'SYSTEM';

export interface Entity {
  id: Id;
  kind: EntityKind;
  name: string;
  accountId: Id;
  jurisdiction: Jurisdiction;
  /** Set for COMPANY entities. */
  companyId: Id | null;
}

// ───────────────────────────── Corporate ─────────────────────────────

export type CompanyKind = 'OPERATING' | 'BANK' | 'HOLDING' | 'SHELL' | 'INSURER';

export interface IncomeStatement {
  tick: number;
  label: string;
  revenue: number;
  ebitda: number;
  depreciation: number;
  ebit: number;
  interestExpense: number;
  interestIncome: number;
  dividendIncome: number;
  exemptDividendIncome: number;
  realizedGains: number;
  exemptGains: number;
  otherIncome: number;
  ebt: number;
  equityMethodIncome: number;
  taxableIncome: number;
  lossCarryforwardUsed: number;
  tax: number;
  netIncome: number;
  taxShield: number;
  dividendsPaid: number;
}

export interface QuarterAccruals {
  interestExpense: number;
  interestIncome: number;
  dividendIncome: number;
  exemptDividendIncome: number;
  realizedGains: number;
  exemptGains: number;
  otherIncome: number;
  dividendsPaid: number;
}

export interface BankBook {
  /** Customer deposits (liability). */
  deposits: number;
  initialDeposits: number;
  depositSpread: number;
  minCapitalRatio: number;
  /** 0..1 depositor confidence; falls with losses, drives runs. */
  confidence: number;
  /** Fraction of deposits that flee per day at zero confidence. */
  runSpeed: number;
  runActive: boolean;
  /** Cumulative write-offs on margin & commercial loans. */
  loanLosses: number;
  /** Short-term wholesale/repo funding (liability) that can be pulled. */
  wholesaleFunding: number;
  /** Margin (call) loans currently funded out of bank cash — synced each tick. */
  callLoansFunded: number;
}

export interface Company {
  id: Id;
  name: string;
  ticker: string;
  kind: CompanyKind;
  jurisdiction: Jurisdiction;
  economyId: Id;
  accountId: Id;
  equityId: Id;
  preferredId: Id | null;
  sharesOutstanding: number;
  /** Book value of productive (non-financial) assets. */
  operatingAssets: number;
  /** Annualized revenue run rate. */
  revenueRunRate: number;
  ebitdaMargin: number;
  /** Annual organic revenue growth. */
  revenueGrowth: number;
  /** Sensitivity of revenue to the output gap. */
  gdpBeta: number;
  /** Annual depreciation as fraction of operating assets. */
  depreciationRate: number;
  /** Quarterly dividend per share. */
  dividendPerShare: number;
  taxLossCarryforward: number;
  retainedEarnings: number;
  accruals: QuarterAccruals;
  statements: IncomeStatement[];
  rating: CreditRating;
  ratingHistory: Array<{ tick: number; rating: CreditRating }>;
  status: 'ACTIVE' | 'BANKRUPT' | 'MERGED';
  bank: BankBook | null;
  /** Passive holders who tender into offers depending on premium. */
  publicFloatAccountId: Id | null;
  tenderPremiumRange: [number, number];
  covenantBreaches: number;
  createdByPlayer: boolean;
}

// ───────────────────────────── Credit & lending ─────────────────────────────

export type LoanKind = 'COMMERCIAL' | 'LBO' | 'CREDIT_LINE' | 'MORTGAGE';

export interface Loan {
  id: Id;
  kind: LoanKind;
  lenderAccountId: Id;
  borrowerAccountId: Id;
  principal: number;
  rateType: 'FIXED' | 'VARIABLE';
  fixedRate: number;
  spread: number;
  economyId: Id;
  originationTick: number;
  maturityTick: number;
  seniority: Seniority;
  covenants: Covenants;
  status: 'ACTIVE' | 'REPAID' | 'DEFAULTED';
  interestPaid: number;
}

export interface CdsContract {
  id: Id;
  buyerAccountId: Id;
  sellerAccountId: Id;
  referenceCompanyId: Id;
  notional: number;
  spreadBps: number;
  startTick: number;
  maturityTick: number;
  status: 'ACTIVE' | 'TRIGGERED' | 'EXPIRED';
  premiumPaid: number;
  payout: number;
  recoveryRate: number | null;
}

export type SwapKind = 'IRS' | 'CCS' | 'FX_FORWARD';

export interface SwapContract {
  id: Id;
  kind: SwapKind;
  /** IRS: pays fixed / receives float. CCS: pays foreign leg. FX_FORWARD: buyer of foreign currency. */
  partyAAccountId: Id;
  partyBAccountId: Id;
  notional: number;
  fixedRate: number;
  /** IRS floating economy, or the foreign economy for CCS/FX forwards. */
  economyId: Id;
  /** FX instrument for CCS/forwards. */
  fxInstrumentId: Id | null;
  /** Initial spot (CCS) or contracted forward rate (FX_FORWARD). */
  strikeRate: number;
  startTick: number;
  maturityTick: number;
  status: 'ACTIVE' | 'MATURED' | 'TERMINATED';
  netPaidToA: number;
}

// ───────────────────────────── Real estate ─────────────────────────────

export interface PropertyMarket {
  economyId: Id;
  priceIndex: number;
  initialPriceIndex: number;
  /** Annual gross rental yield. */
  rentalYield: number;
  /** Annualized recent price change (momentum/extrapolation). */
  momentum: number;
  /** Foreclosed units awaiting sale (depress prices). */
  foreclosureOverhang: number;
  transactionCost: number;
}

export interface MortgagePool {
  id: Id;
  name: string;
  economyId: Id;
  originalPrincipal: number;
  principal: number;
  variableShare: number;
  fixedRate: number;
  spread: number;
  /** Loan-to-value at origination (vs price index at origination). */
  originationLtv: number;
  originationPriceIndex: number;
  /** Borrower debt-service capacity: annual payment rate at which defaults take off. */
  affordabilityRate: number;
  subprime: boolean;
  recoveryRate: number;
  /** Annual scheduled amortization rate. */
  amortizationRate: number;
  /** Current annualized default rate (diagnostic). */
  defaultRate: number;
  cumulativeDefaults: number;
  cumulativeLosses: number;
  /** Interest income per tick paid to MBS holders (diagnostic). */
  lastInterest: number;
  /** MBS tranches funded by this pool (senior first). Empty => held by bank directly. */
  trancheIds: Id[];
  /** If not securitized, the bank account holding the loans. */
  holderAccountId: Id | null;
}

// ───────────────────────────── Commodities ─────────────────────────────

export interface CommodityState {
  id: Id;
  name: string;
  unit: string;
  maxStorageCapacity: number;
  /** Inventory held by the anonymous physical industry (outside modeled accounts). */
  industryInventory: number;
  productionPerTick: number;
  consumptionPerTick: number;
  /** Storage_Cost_Per_Tick = C0 + k / (1 - utilization)^2 */
  storageC0: number;
  storageK: number;
  /** Penalty per unit for unstored deliveries / failed deliveries at expiry. */
  deliveryPenalty: number;
  /** Long-run marginal cost anchor used by commercial agents. */
  longRunPrice: number;
  lastStorageCost: number;
}
