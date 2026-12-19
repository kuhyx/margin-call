/// Imperative world-construction helpers used by the declarative scenario
/// schema (schema.dart). Every helper creates plain-data state only.
library;

import 'package:margin_call/engine/core/rng.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/company_factory.dart';
import 'package:margin_call/engine/market/orderbook.dart';

const int schemaVersion = 1;
const String systemEntity = 'ENT:SYSTEM';
const String systemAccount = 'ACC:SYSTEM';

WorldState emptyWorld({
  required String scenarioId,
  required String scenarioName,
  required int startYear,
  required int seed,
  required int durationTicks,
  required String numeraire,
}) {
  final w = WorldState(
    schemaVersion: schemaVersion,
    scenarioId: scenarioId,
    scenarioName: scenarioName,
    startYear: startYear,
    seed: seed,
    rng: seedRng(seed),
    tick: 0,
    seq: 0,
    durationTicks: durationTicks,
    numeraire: numeraire,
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
    counters: WorldCounters(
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
    ),
    systemAccountId: systemAccount,
    config: WorldConfig(
      borrowFeeDivisor: 240 * 8,
      equityRiskPremium: 0.05,
      maxEvents: 2000,
      maxCandles: 2400,
      maxRecentFills: 500,
      depositSpread: 0.01,
    ),
  );
  w.entities[systemEntity] = Entity(
    id: systemEntity,
    kind: 'SYSTEM',
    name: 'Market (dispersed investors)',
    accountId: systemAccount,
    jurisdiction: 'OFFSHORE_HAVEN',
  );
  createAccount(
    w,
    id: systemAccount,
    ownerId: systemEntity,
    name: 'System',
    economyId: 'NUM',
    cash: 0,
    unlimited: true,
  );
  return w;
}

/// The `fx` option of [EconomyOpts] (TS: FxRegimeState minus runtime fields,
/// plus symbol / pppFairValue / tickSize).
class EconomyFxOpts {
  EconomyFxOpts({
    required this.regime,
    required this.pegRate,
    required this.floorPrice,
    required this.ceilingPrice,
    required this.reserves,
    required this.m0Supply,
    required this.defenseTriggerReserveFraction,
    required this.defenseRate,
    required this.painThresholdOutputGap,
    required this.maxDefenseTicks,
    required this.defenseClipNotional,
    required this.symbol,
    required this.pppFairValue,
    this.tickSize,
  });

  String regime;
  double pegRate;
  double floorPrice;
  double ceilingPrice;
  double reserves;
  double m0Supply;
  double defenseTriggerReserveFraction;
  double defenseRate;
  double painThresholdOutputGap;
  int maxDefenseTicks;
  double defenseClipNotional;
  String symbol;
  double pppFairValue;
  double? tickSize;
}

class EconomyOpts {
  EconomyOpts({
    required this.id,
    required this.name,
    required this.currency,
    this.isNumeraire,
    this.gdp,
    this.inflation,
    this.targetInflation,
    this.neutralRate,
    this.baseRate,
    this.outputGap,
    this.potentialGrowth,
    this.rateSensitivity,
    this.phillipsSlope,
    this.rateSmoothing,
    this.demandShock,
    this.fx,
  });

  String id;
  String name;
  String currency;
  bool? isNumeraire;
  double? gdp;
  double? inflation;
  double? targetInflation;
  double? neutralRate;
  double? baseRate;
  double? outputGap;
  double? potentialGrowth;
  double? rateSensitivity;
  double? phillipsSlope;
  double? rateSmoothing;
  double? demandShock;
  EconomyFxOpts? fx;
}

Economy addEconomy(WorldState w, EconomyOpts o) {
  final cbEntity = 'ENT:CB:${o.id}';
  final cbAccount = 'ACC:CB:${o.id}';
  w.entities[cbEntity] = Entity(
    id: cbEntity,
    kind: 'CENTRAL_BANK',
    name: '${o.name} Central Bank',
    accountId: cbAccount,
    jurisdiction: 'ONSHORE_HIGH_TAX',
  );
  createAccount(
    w,
    id: cbAccount,
    ownerId: cbEntity,
    name: '${o.name} Central Bank',
    economyId: o.id,
    cash: o.fx?.reserves ?? 0,
    unlimited: o.fx == null,
  );
  final gdp = o.gdp ?? 1000000;
  final gap = o.outputGap ?? 0;
  final base = o.baseRate ?? 0.04;
  final e = Economy(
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
    centralBankAccountId: cbAccount,
    sovereignRating: 'AAA',
  );
  final fx = o.fx;
  if (fx != null) {
    final iid = 'FX:${o.currency}';
    final inst = FxSpotInstrument(
      id: iid,
      symbol: fx.symbol,
      name: '${o.currency}/${w.numeraire}',
      economyId: o.id,
      tickSize: fx.tickSize ?? 0.0001,
      multiplier: 1,
      listed: true,
      shortable: true,
      borrowSpread: 0.01,
      maxShortInterest: 2,
      shortInterest: 0,
      referencePrice: fx.pegRate,
      halted: false,
      delisted: false,
      baseCurrency: o.currency,
      baseEconomyId: o.id,
      pppFairValue: fx.pppFairValue,
    );
    addInstrument(w, inst);
    e.fx = FxRegimeState(
      instrumentId: iid,
      regime: fx.regime,
      pegRate: fx.pegRate,
      floorPrice: fx.floorPrice,
      ceilingPrice: fx.ceilingPrice,
      reserves: fx.reserves,
      initialReserves: fx.reserves,
      m0Supply: fx.m0Supply,
      defenseTriggerReserveFraction: fx.defenseTriggerReserveFraction,
      defenseRate: fx.defenseRate,
      painThresholdOutputGap: fx.painThresholdOutputGap,
      maxDefenseTicks: fx.maxDefenseTicks,
      defenseTicks: 0,
      defenseAbandoned: false,
      snapped: false,
      defenseClipNotional: fx.defenseClipNotional,
    );
  }
  w.economies[e.id] = e;
  return e;
}

Instrument addInstrument(WorldState w, Instrument inst) {
  w.instruments[inst.id] = inst;
  if (inst.listed) w.books[inst.id] = createBook(inst.id);
  return inst;
}

/// Returns the new entity's account id.
String addEntity(
  WorldState w, {
  required String id,
  required String kind,
  required String name,
  required String economyId,
  required double cash,
  String? jurisdiction,
  MarginPatch? margin,
}) {
  final ent = 'ENT:$id';
  final acc = 'ACC:$id';
  w.entities[ent] = Entity(
    id: ent,
    kind: kind,
    name: name,
    accountId: acc,
    jurisdiction: jurisdiction ?? 'ONSHORE_HIGH_TAX',
  );
  createAccount(
    w,
    id: acc,
    ownerId: ent,
    name: name,
    economyId: economyId,
    cash: cash,
    margin: margin == null
        ? null
        : const MarginPatch(enabled: true).merge(margin),
  );
  if (kind == 'PLAYER') w.playerEntityId = ent;
  return acc;
}

/// The `bank` option of [CompanyOpts].
class CompanyBankOpts {
  CompanyBankOpts({
    required this.deposits,
    this.wholesaleFunding,
    this.minCapitalRatio,
    this.runSpeed,
  });

  double deposits;
  double? wholesaleFunding;
  double? minCapitalRatio;
  double? runSpeed;
}

class CompanyOpts {
  CompanyOpts({
    required this.id,
    required this.name,
    required this.ticker,
    required this.economyId,
    required this.shares,
    required this.price,
    required this.cash,
    this.kind,
    this.jurisdiction,
    this.listed,
    this.floatShares,
    this.maxShortInterest,
    this.borrowSpread,
    this.operatingAssets,
    this.revenue,
    this.ebitdaMargin,
    this.revenueGrowth,
    this.gdpBeta,
    this.depreciationRate,
    this.dividendPerShare,
    this.rating,
    this.bank,
    this.publicFloat,
  });

  String id;
  String name;
  String ticker;
  String? kind;
  String? jurisdiction;
  String economyId;
  double shares;
  double price;
  double cash;
  bool? listed;
  double? floatShares;
  double? maxShortInterest;
  double? borrowSpread;
  double? operatingAssets;
  double? revenue;
  double? ebitdaMargin;
  double? revenueGrowth;
  double? gdpBeta;
  double? depreciationRate;
  double? dividendPerShare;
  String? rating;
  CompanyBankOpts? bank;

  /// Shares held by the dispersed public float account. Defaults to all
  /// shares.
  double? publicFloat;
}

Company addCompany(WorldState w, CompanyOpts o) {
  final c = createCompanyRecord(
    w,
    CompanyRecordOpts(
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
      maxShortInterest: o.maxShortInterest,
      borrowSpread: o.borrowSpread,
    ),
  );
  final bank = o.bank;
  c
    ..operatingAssets = o.operatingAssets ?? 0
    ..revenueRunRate = o.revenue ?? 0
    ..ebitdaMargin = o.ebitdaMargin ?? 0.2
    ..revenueGrowth = o.revenueGrowth ?? 0.02
    ..gdpBeta = o.gdpBeta ?? 1
    ..depreciationRate = o.depreciationRate ?? 0.05
    ..dividendPerShare = o.dividendPerShare ?? 0
    ..rating = o.rating ?? 'A'
    ..bank = bank == null
        ? null
        : BankBook(
            deposits: bank.deposits,
            initialDeposits: bank.deposits,
            depositSpread: 0.01,
            minCapitalRatio: bank.minCapitalRatio ?? 0.04,
            confidence: 1,
            runSpeed: bank.runSpeed ?? 0.08,
            runActive: false,
            loanLosses: 0,
            wholesaleFunding: bank.wholesaleFunding ?? 0,
            callLoansFunded: 0,
          );
  final floatQty = o.publicFloat ?? o.shares;
  if (floatQty > 0) {
    final pub = addEntity(
      w,
      id: 'PUB:${o.ticker}',
      kind: 'PUBLIC',
      name: '${o.ticker} public shareholders',
      economyId: o.economyId,
      cash: 0,
    );
    w.accounts[pub]!.positions[c.equityId] = Position(
      qty: floatQty,
      avgCost: o.price,
      realizedPnl: 0,
    );
    c.publicFloatAccountId = pub;
  }
  return c;
}

void giveUnits(
  WorldState w,
  String accountId,
  String instrumentId,
  double qty, [
  double? price,
]) {
  final inst = w.instruments[instrumentId]!;
  final acct = w.accounts[accountId]!;
  final px = price ?? inst.referencePrice;
  if (qty < 0) inst.shortInterest += -qty;
  acct.positions[instrumentId] = Position(
    qty: qty,
    avgCost: px,
    realizedPnl: 0,
  );
}

FutureInstrument addFuture(
  WorldState w, {
  required String id,
  required String symbol,
  required String commodityId,
  required String economyId,
  required int expiryTick,
  required double contractSize,
  required double price,
  double? tickSize,
}) {
  final f = FutureInstrument(
    id: id,
    symbol: symbol,
    name: symbol,
    economyId: economyId,
    tickSize: tickSize ?? 0.01,
    multiplier: contractSize,
    listed: true,
    shortable: true,
    // Futures have no borrow constraint. Finite (not Infinity) so saves
    // round-trip through JSON.
    maxShortInterest: 1000000000000,
    borrowSpread: 0.01,
    shortInterest: 0,
    referencePrice: price,
    halted: false,
    delisted: false,
    commodityId: commodityId,
    expiryTick: expiryTick,
    contractSize: contractSize,
    settled: false,
  );
  addInstrument(w, f);
  return f;
}

void addAgent(WorldState w, AgentState a) {
  w.agents.add(a);
}
