/// 1992 Black Wednesday: GBP pegged to DEM inside the ERM with fractional
/// reserves. Macro funds borrow GBP on variable-rate credit (r_base(GBP) +
/// spread), sell it into the Bank of England's floor bid, and earn DEM
/// interest on the proceeds. When reserves fall below the trigger the BoE
/// hikes to 15%: variable-rate UK mortgages reset, defaults spike, the output
/// gap collapses, the hike is abandoned, reserves hit zero and the peg snaps
/// to FREE_FLOATING.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

const String _de = 'DE';
const String _uk = 'UK';
const String _gbp = 'FX:GBP';

WorldState _build([int? seed]) {
  seed ??= 1992;
  final w = emptyWorld(
    scenarioId: 'black-wednesday-1992',
    scenarioName: '1992 Black Wednesday',
    startYear: 1992,
    seed: seed,
    durationTicks: 320,
    numeraire: 'DEM',
  );
  addEconomy(
    w,
    EconomyOpts(
      id: _de,
      name: 'Germany',
      currency: 'DEM',
      isNumeraire: true,
      gdp: 400000000000,
      inflation: 0.04,
      baseRate: 0.0975,
      rateSensitivity: 0.4,
    ),
  );
  addEconomy(
    w,
    EconomyOpts(
      id: _uk,
      name: 'United Kingdom',
      currency: 'GBP',
      gdp: 300000000000,
      inflation: 0.037,
      baseRate: 0.1,
      outputGap: -0.01,
      rateSensitivity: 1.6,
      demandShock: -0.02,
      fx: EconomyFxOpts(
        regime: 'PEGGED',
        pegRate: 2.95,
        floorPrice: 2.778,
        ceilingPrice: 3.13,
        reserves: 20000000000,
        m0Supply: 24000000000,
        defenseTriggerReserveFraction: 0.55,
        defenseRate: 0.15,
        painThresholdOutputGap: -0.035,
        maxDefenseTicks: 64,
        defenseClipNotional: 800000000,
        symbol: 'GBPDEM',
        pppFairValue: 2.45,
      ),
    ),
  );
  addAgent(w, cbDeskAgent(_uk));

  // UK housing: 90% variable-rate mortgages repricing off r_base(GBP).
  w.propertyMarkets[_uk] = PropertyMarket(
    economyId: _uk,
    priceIndex: 100,
    initialPriceIndex: 100,
    rentalYield: 0.06,
    momentum: -0.02,
    foreclosureOverhang: 0,
    transactionCost: 0.03,
  );
  w.mortgagePools['POOL:UK'] = MortgagePool(
    id: 'POOL:UK',
    name: 'UK variable-rate mortgages',
    economyId: _uk,
    originalPrincipal: 80000000000,
    principal: 80000000000,
    variableShare: 0.9,
    fixedRate: 0.11,
    spread: 0.015,
    originationLtv: 0.85,
    originationPriceIndex: 100,
    affordabilityRate: 0.13,
    subprime: false,
    recoveryRate: 0.7,
    amortizationRate: 0.03,
    defaultRate: 0,
    cumulativeDefaults: 0,
    cumulativeLosses: 0,
    lastInterest: 0,
    trancheIds: [],
  );

  const credit = MarginPatch(
    initialRatio: 0.1,
    maintenanceRatio: 0.05,
    creditSpread: 0.01,
    borrowSpread: 0.005,
    lenderBankCompanyId: null,
  );
  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: _de,
    cash: 5000000,
    margin: credit,
  );

  // Interbank FX dealers.
  final mm = addEntity(
    w,
    id: 'FXMM',
    kind: 'AGENT',
    name: 'Interbank FX dealers',
    economyId: _de,
    cash: 6000000000,
  );
  giveUnits(w, mm, _gbp, 800000000, 2.95);
  addAgent(
    w,
    mmAgent('MM:FX', mm, [
      quote(
        _gbp,
        sizePerLevel: 30000000,
        maxInventory: 1200000000,
        inventorySkew: 0.01,
        halfSpreadBps: 5,
        levelStepBps: 10,
      ),
    ]),
  );

  // Macro fund: GBP is overvalued vs PPP -> borrow GBP and sell it into the
  // floor.
  final qf = addEntity(
    w,
    id: 'QUANTUM',
    kind: 'AGENT',
    name: 'Quantum macro fund',
    economyId: _de,
    cash: 2400000000,
    margin: credit,
  );
  final qfTarget = target(
    _gbp,
    model: 'FIXED',
    fixedValue: 2.45,
    beliefNoise: 0.01,
    maxPosition: 0,
    minPosition: -8000000000,
    threshold: 0.04,
    aggressiveness: 0.05,
    clip: 120000000,
  );
  addAgent(w, valueAgent('VF:QUANTUM', qf, [qfTarget]));

  // Copy-cat speculators pile in once sterling sags.
  final crowd = addEntity(
    w,
    id: 'SPECS',
    kind: 'AGENT',
    name: 'Currency speculators',
    economyId: _de,
    cash: 1200000000,
    margin: credit,
  );
  addAgent(
    w,
    momentumAgent(
      'MOM:SPECS',
      crowd,
      [_gbp],
      allowShort: true,
      entryThreshold: 0.004,
      clip: 60000000,
      maxPosition: 3000000000,
      lookbackTicks: 24,
      trailingStop: 0.5,
    ),
  );

  schedule(
    w,
    4,
    NewsAction(headline: 'Bundesbank refuses to cut rates; ERM tensions rise'),
    'Bundesbank holds at 9.75%',
  );
  schedule(
    w,
    40,
    NewsAction(headline: 'Lamont: sterling will stay in the ERM'),
    'Chancellor pledges to defend sterling',
  );
  return w;
}

final ScenarioDef blackWednesday1992 = ScenarioDef(
  id: 'black-wednesday-1992',
  name: '1992 Black Wednesday',
  year: 1992,
  description:
      'Sterling is pegged at 2.95 DEM with a 2.778 floor. Short sellers '
      'borrow GBP, sell into the Bank of England bid and drain reserves; the '
      'defensive hike crushes UK mortgages until the peg snaps.',
  durationTicks: 320,
  objectives: [
    ScenarioObjective(
      id: 'pegSnap',
      description: 'GBP peg snaps to free floating',
      counter: 'pegSnaps',
      threshold: 0,
    ),
    ScenarioObjective(
      id: 'mortgagePain',
      description: 'Variable-rate mortgage defaults spike',
      counter: 'mortgageDefaults',
      threshold: 0,
    ),
  ],
  build: _build,
);
