/// 2021 Gamma Squeeze. A struggling retailer is >100% shorted. A hyped retail
/// crowd buys short-dated OTM calls; the options dealer (OptionsDeltaHedger)
/// keeps Held_Shares = -Net_Option_Delta and buys stock as delta and gamma
/// rise, pushing S up, which raises delta further and margin-calls the
/// shorts, whose forced MARKET buy-ins add fuel.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

const String _us = 'US';

/// Real scale: GameStop had ~50M shares in float, so the player's \$500K is
/// a drop in the book; the squeeze comes from the shorts and dealers, not you.
const double _k = 50;

WorldState _build([int? seed]) {
  seed ??= 2021;
  final w = emptyWorld(
    scenarioId: 'gamma-squeeze-2021',
    scenarioName: '2021 Gamma Squeeze',
    startYear: 2021,
    seed: seed,
    durationTicks: 240,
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
      inflation: 0.014,
      baseRate: 0.001,
      outputGap: -0.02,
    ),
  );
  final gme = addCompany(
    w,
    CompanyOpts(
      id: 'GME',
      name: 'GameStop',
      ticker: 'GME',
      economyId: _us,
      shares: 1000000 * _k,
      floatShares: 1000000 * _k,
      price: 20,
      cash: 5000000 * _k,
      operatingAssets: 20000000 * _k,
      revenue: 50000000 * _k,
      ebitdaMargin: 0.02,
      revenueGrowth: -0.05,
      maxShortInterest: 1.6,
      borrowSpread: 0.2,
    ),
  );
  final eq = gme.equityId;
  w.vols[eq] = VolState(
    underlyingId: eq,
    baseVol: 0.8,
    volPerContract: 0.00002 / _k,
    maxVol: 4,
    halfSpreadVol: 0.05,
    realizedVol: 0.8,
  );
  const shortMargin = MarginPatch(
    initialRatio: 0.5,
    maintenanceRatio: 0.3,
    creditSpread: 0.01,
    borrowSpread: 0.05,
    lenderBankCompanyId: null,
  );

  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: _us,
    cash: 500000,
    margin: const MarginPatch(
      initialRatio: 0.5,
      maintenanceRatio: 0.25,
      creditSpread: 0.01,
      borrowSpread: 0.05,
      lenderBankCompanyId: null,
    ),
  );

  // Short hedge funds: 1.4M shares short (140% of float), cash = short
  // proceeds + collateral.
  const shorts = <(String, double)>[
    ('MELVIN', 700000 * _k),
    ('CITRON', 400000 * _k),
    ('MAPLE', 300000 * _k),
  ];
  for (final (id, qty) in shorts) {
    final acc = addEntity(
      w,
      id: id,
      kind: 'AGENT',
      name: '${id[0]}${id.substring(1).toLowerCase()} Capital',
      economyId: _us,
      cash: qty * 20 * 1.6,
      margin: shortMargin,
    );
    giveUnits(w, acc, eq, -qty, 20);
  }

  // Exchange market maker (thin book).
  final mm = addEntity(
    w,
    id: 'CITADEL',
    kind: 'AGENT',
    name: 'Equity market maker',
    economyId: _us,
    cash: 20000000 * _k,
    margin: shortMargin,
  );
  giveUnits(w, mm, eq, 100000 * _k, 20);
  // A cash-only liquidity provider (no margin, so it can never be
  // margin-called or short): wider quotes, but the book always has a bid.
  final lp = addEntity(
    w,
    id: 'VIRTU',
    kind: 'AGENT',
    name: 'Cash liquidity provider',
    economyId: _us,
    cash: 30000000 * _k,
  );
  addAgent(
    w,
    mmAgent('MM:LP', lp, [
      quote(
        eq,
        sizePerLevel: 1000 * _k,
        levels: 4,
        maxInventory: 150000 * _k,
        halfSpreadBps: 150,
        levelStepBps: 100,
        inventorySkew: 0.05,
      ),
    ]),
  );
  addAgent(
    w,
    mmAgent('MM:EQ', mm, [
      quote(
        eq,
        sizePerLevel: 1500 * _k,
        levels: 6,
        maxInventory: 200000 * _k,
        halfSpreadBps: 20,
        levelStepBps: 60,
        inventorySkew: 0.08,
      ),
    ]),
  );

  // Options dealer / delta hedger: writes the calls and hedges in the
  // underlying.
  final dealer = addEntity(
    w,
    id: 'DEALER',
    kind: 'AGENT',
    name: 'Options dealer',
    economyId: _us,
    cash: 60000000 * _k,
    margin: const MarginPatch(
      initialRatio: 0.1,
      maintenanceRatio: 0.02,
      creditSpread: 0.01,
      borrowSpread: 0.05,
      lenderBankCompanyId: null,
    ),
  );
  addAgent(w, hedgerAgent('HEDGE:DEALER', dealer, [eq], (20000 * _k).toInt()));

  // Value fund believes fair ~ $18 and leans against the rally (supplies
  // shares).
  final vf = addEntity(
    w,
    id: 'VALUE',
    kind: 'AGENT',
    name: 'Value fund',
    economyId: _us,
    cash: 5000000 * _k,
  );
  giveUnits(w, vf, eq, 150000 * _k, 20);
  addAgent(
    w,
    valueAgent('VF:VALUE', vf, [
      target(
        eq,
        model: 'FIXED',
        fixedValue: 18,
        maxPosition: 150000 * _k,
        minPosition: 0,
        clip: 2000 * _k,
        threshold: 0.1,
      ),
    ]),
  );

  // WallStreetBets: momentum crowd + OTM call buying when hyped.
  final wsb = addEntity(
    w,
    id: 'WSB',
    kind: 'AGENT',
    name: 'WallStreetBets',
    economyId: _us,
    cash: 15000000 * _k,
  );
  const wsbId = 'MOM:WSB';
  addAgent(
    w,
    momentumAgent(
      wsbId,
      wsb,
      [eq],
      clip: 3000 * _k,
      maxPosition: 300000 * _k,
      entryThreshold: 0.01,
      trailingStop: 0.4,
      hype: 0,
      hypeDecayPerDay: 0.02,
      callBuying: CallBuyingPlan(
        moneyness: 1.3,
        expiryOffsetTicks: 40,
        contractsPerTick: (300 * _k).toInt(),
        maxContracts: 12000 * _k,
      ),
    ),
  );

  schedule(
    w,
    16,
    NewsAction(headline: 'Short interest hits 140% of float'),
    'Short interest hits 140% of float',
  );
  schedule(
    w,
    24,
    HypeAction(agentIds: [wsbId], value: 1),
    'r/WallStreetBets: "GME to the moon"',
  );
  schedule(
    w,
    120,
    HypeAction(agentIds: [wsbId], value: 1),
    'Musk tweets "Gamestonk!!"',
  );
  return w;
}

final ScenarioDef gammaSqueeze2021 = ScenarioDef(
  id: 'gamma-squeeze-2021',
  name: '2021 Gamma Squeeze',
  year: 2021,
  description:
      'Short interest is 140% of float. Retail buys weekly OTM calls, dealers '
      'delta-hedge by buying shares, and the short hedge funds are '
      'margin-called into a squeeze.',
  durationTicks: 240,
  objectives: [
    ScenarioObjective(
      id: 'hedging',
      description: 'Dealer delta-hedge buying of the underlying',
      counter: 'hedgeSharesBought',
      threshold: 0,
    ),
    ScenarioObjective(
      id: 'shortsCalled',
      description: 'Short sellers margin-called',
      counter: 'marginCalls',
      threshold: 0,
    ),
  ],
  build: _build,
);
