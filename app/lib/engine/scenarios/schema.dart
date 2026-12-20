/// Declarative scenario definition + agent factories shared by presets and the
/// Scenario Editor.
library;

import 'package:margin_call/engine/core/types.dart';

class ScenarioObjective {
  ScenarioObjective({
    required this.id,
    required this.description,
    required this.counter,
    required this.threshold,
  });

  String id;
  String description;

  /// Counter (a WorldCounters field name) that must become > threshold for
  /// the crisis to have "happened".
  String counter;
  double threshold;
}

class ScenarioDef {
  ScenarioDef({
    required this.id,
    required this.name,
    required this.year,
    required this.description,
    required this.durationTicks,
    required this.objectives,
    required this.build,
  });

  String id;
  String name;
  int year;
  String description;
  int durationTicks;
  List<ScenarioObjective> objectives;
  WorldState Function([int? seed]) build;
}

num _counterValue(WorldCounters c, String name) => switch (name) {
  'marginCalls' => c.marginCalls,
  'forcedLiquidations' => c.forcedLiquidations,
  'forcedLiquidationNotional' => c.forcedLiquidationNotional,
  'pegSnaps' => c.pegSnaps,
  'cdsPayouts' => c.cdsPayouts,
  'cdsPayoutNotional' => c.cdsPayoutNotional,
  'bankruptcies' => c.bankruptcies,
  'bankRuns' => c.bankRuns,
  'negativePriceTrades' => c.negativePriceTrades,
  'deliveryPenalties' => c.deliveryPenalties,
  'hedgeSharesBought' => c.hedgeSharesBought,
  'ratingDowngrades' => c.ratingDowngrades,
  'mortgageDefaults' => c.mortgageDefaults,
  _ => throw ArgumentError.value(name, 'counter'),
};

Map<String, bool> crisisReached(WorldState w, ScenarioDef def) {
  final out = <String, bool>{};
  for (final o in def.objectives) {
    out[o.id] = _counterValue(w.counters, o.counter) > o.threshold;
  }
  return out;
}

void schedule(
  WorldState w,
  int tick,
  TimelineAction action, [
  String? headline,
]) {
  w.timeline.add(
    TimelineEvent(tick: tick, action: action, headline: headline, fired: false),
  );
}

MarketMakerQuote quote(
  String instrumentId, {
  int? levels,
  double? sizePerLevel,
  double? halfSpreadBps,
  double? levelStepBps,
  double? maxInventory,
  double? inventorySkew,
  double? targetInventory,
  String? anchor,
  double? fairWeight,
  int? withdrawBeforeExpiry,
  double? minHalfSpread,
}) {
  return MarketMakerQuote(
    instrumentId: instrumentId,
    levels: levels ?? 5,
    sizePerLevel: sizePerLevel ?? 100,
    halfSpreadBps: halfSpreadBps ?? 20,
    levelStepBps: levelStepBps ?? 30,
    maxInventory: maxInventory ?? 5000,
    inventorySkew: inventorySkew ?? 0.02,
    targetInventory: targetInventory,
    anchor: anchor ?? 'LAST',
    fairWeight: fairWeight ?? 0,
    withdrawBeforeExpiry: withdrawBeforeExpiry ?? 0,
    minHalfSpread: minHalfSpread ?? 0,
  );
}

AgentState mmAgent(String id, String accountId, List<MarketMakerQuote> quotes) {
  return MarketMakerState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    quotes: quotes,
    etfArb: [],
  );
}

ValueTarget target(
  String instrumentId, {
  String? model,
  double? fixedValue,
  double? beliefNoise,
  double? maxPosition,
  double? minPosition,
  double? threshold,
  double? aggressiveness,
  double? clip,
  int? closeBeforeExpiry,
}) {
  return ValueTarget(
    instrumentId: instrumentId,
    model: model ?? 'EARNINGS',
    fixedValue: fixedValue ?? 0,
    beliefNoise: beliefNoise ?? 0.05,
    maxPosition: maxPosition ?? 1000,
    minPosition: minPosition ?? 0,
    threshold: threshold ?? 0.05,
    aggressiveness: aggressiveness ?? 0.2,
    clip: clip ?? 100,
    closeBeforeExpiry: closeBeforeExpiry ?? 0,
  );
}

AgentState valueAgent(String id, String accountId, List<ValueTarget> targets) {
  return FundamentalValueFundState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    targets: targets,
    beliefs: {},
    cdsStrategy: [],
  );
}

AgentState momentumAgent(
  String id,
  String accountId,
  List<String> instrumentIds, {
  int? lookbackTicks,
  double? entryThreshold,
  double? clip,
  double? maxPosition,
  double? hype,
  double? hypeDecayPerDay,
  double? trailingStop,
  bool? allowShort,
  CallBuyingPlan? callBuying,
  Map<String, double>? peakPrice,
}) {
  return MomentumChaserState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    instrumentIds: instrumentIds,
    lookbackTicks: lookbackTicks ?? 16,
    entryThreshold: entryThreshold ?? 0.02,
    clip: clip ?? 50,
    maxPosition: maxPosition ?? 2000,
    hype: hype ?? 0,
    hypeDecayPerDay: hypeDecayPerDay ?? 0.05,
    trailingStop: trailingStop ?? 0.15,
    allowShort: allowShort ?? false,
    callBuying: callBuying,
    peakPrice: peakPrice ?? {},
  );
}

AgentState noiseAgent(
  String id,
  String accountId,
  List<String> instrumentIds, {
  double? orderProbability,
  double? clip,
  double? maxDeviation,
}) {
  return NoiseTraderState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    instrumentIds: instrumentIds,
    orderProbability: orderProbability ?? 0.5,
    clip: clip ?? 100,
    maxDeviation: maxDeviation ?? 1000,
    baseline: {},
  );
}

AgentState hedgerAgent(
  String id,
  String accountId,
  List<String> underlyingIds, [
  int maxOrderPerTick = 5000,
]) {
  return OptionsDeltaHedgerState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    underlyingIds: underlyingIds,
    rebalanceThreshold: 10,
    maxOrderPerTick: maxOrderPerTick,
    lastNetDelta: {},
    hedgeVolumeBought: 0,
    hedgeVolumeSold: 0,
  );
}

AgentState bankAgent(
  String id,
  String accountId,
  String companyId, {
  double? callLoansBelowConfidence,
  double? calledMaintenanceRatio,
  double? fireSaleClip,
}) {
  return CommercialBankAIState(
    id: id,
    name: id,
    accountId: accountId,
    active: true,
    companyId: companyId,
    callLoansBelowConfidence: callLoansBelowConfidence ?? 0.7,
    calledMaintenanceRatio: calledMaintenanceRatio ?? 0.3,
    loansCalled: false,
    fireSaleClip: fireSaleClip ?? 500,
  );
}

AgentState cbDeskAgent(String economyId) {
  return CentralBankDeskState(
    id: 'CBDESK:$economyId',
    name: '$economyId FX desk',
    accountId: 'ACC:CB:$economyId',
    active: true,
    economyId: economyId,
  );
}
