/// 2008 Subprime / CDS contagion. Variable-rate subprime mortgages are pooled
/// into tranched MBS held by a thinly capitalized, wholesale-funded bank. The
/// Fed tightens and house prices roll over; payment shock + negative equity
/// drive defaults, losses climb the tranche stack, MBS are downgraded
/// AAA -> D, the bank fails, and naked CDS buyers collect Par - Recovery.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

const String _us = 'US';
const String _pool = 'POOL:SUB';

/// Real scale: the pool, Lehman, the dealers and the bond funds are 100x what
/// they were, so the player's \$5M trades in a market of billions.
const double _k = 100;

MbsInstrument _tranche(
  String id,
  String symbol,
  double attachment,
  double detachment,
  double poolFace,
  String rating,
) {
  final units = ((detachment - attachment) * poolFace) / 100;
  final a = jsStr(attachment * 100);
  final d = jsStr(detachment * 100);
  return MbsInstrument(
    id: id,
    symbol: symbol,
    name: '$symbol ($a-$d%)',
    economyId: _us,
    tickSize: 0.01,
    multiplier: 1,
    listed: true,
    shortable: false,
    borrowSpread: 0.01,
    maxShortInterest: 0.5,
    shortInterest: 0,
    referencePrice: 100,
    halted: false,
    delisted: false,
    poolId: _pool,
    attachment: attachment,
    detachment: detachment,
    unitsOutstanding: units,
    faceAtIssue: 100,
    currentFace: 100,
    couponSpread: rating == 'AAA'
        ? 0.004
        : rating == 'A'
        ? 0.015
        : 0.05,
    rating: rating,
    initialRating: rating,
  );
}

WorldState _build([int? seed]) {
  seed ??= 2008;
  final w = emptyWorld(
    scenarioId: 'subprime-2008',
    scenarioName: '2008 Subprime & CDS Contagion',
    startYear: 2007,
    seed: seed,
    durationTicks: 480,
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
      inflation: 0.03,
      baseRate: 0.045,
      outputGap: 0.01,
      rateSensitivity: 0.6,
    ),
  );

  w.propertyMarkets[_us] = PropertyMarket(
    economyId: _us,
    priceIndex: 100,
    initialPriceIndex: 100,
    rentalYield: 0.035,
    momentum: 0.05,
    foreclosureOverhang: 0,
    transactionCost: 0.06,
  );
  const poolFace = 300000000.0 * _k;
  w.mortgagePools[_pool] = MortgagePool(
    id: _pool,
    name: 'Subprime 2/28 ARM pool',
    economyId: _us,
    originalPrincipal: poolFace,
    principal: poolFace,
    variableShare: 0.85,
    fixedRate: 0.075,
    spread: 0.045,
    originationLtv: 0.97,
    originationPriceIndex: 100,
    affordabilityRate: 0.097,
    subprime: true,
    recoveryRate: 0.55,
    amortizationRate: 0.02,
    defaultRate: 0,
    cumulativeDefaults: 0,
    cumulativeLosses: 0,
    lastInterest: 0,
    trancheIds: ['MBS:EQ', 'MBS:MEZZ', 'MBS:SNR'],
  );
  addInstrument(w, _tranche('MBS:EQ', 'SUB-E', 0, 0.05, poolFace, 'BB'));
  addInstrument(w, _tranche('MBS:MEZZ', 'SUB-M', 0.05, 0.2, poolFace, 'A'));
  addInstrument(w, _tranche('MBS:SNR', 'SUB-S', 0.2, 1, poolFace, 'AAA'));

  // Lehman: ~4% capital, funded with deposits + overnight repo, stuffed with
  // MBS.
  final leh = addCompany(
    w,
    CompanyOpts(
      id: 'LEH',
      name: 'Lehman Brothers',
      ticker: 'LEH',
      kind: 'BANK',
      economyId: _us,
      shares: 1000000 * _k,
      price: 60,
      cash: 36000000 * _k,
      rating: 'A',
      bank: CompanyBankOpts(
        deposits: 60000000 * _k,
        wholesaleFunding: 150000000 * _k,
        minCapitalRatio: 0.04,
        runSpeed: 0.15,
      ),
    ),
  );
  giveUnits(w, leh.accountId, 'MBS:SNR', 1500000 * _k, 100);
  giveUnits(w, leh.accountId, 'MBS:MEZZ', 400000 * _k, 100);
  final aig = addCompany(
    w,
    CompanyOpts(
      id: 'AIG',
      name: 'AIG Financial Products',
      ticker: 'AIG',
      kind: 'INSURER',
      economyId: _us,
      shares: 1000000 * _k,
      price: 70,
      cash: 80000000 * _k,
      rating: 'AAA',
    ),
  );

  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: _us,
    cash: 5000000,
    margin: const MarginPatch(
      initialRatio: 0.2,
      maintenanceRatio: 0.1,
      creditSpread: 0.015,
      borrowSpread: 0.01,
      lenderBankCompanyId: null,
    ),
  );

  final mm = addEntity(
    w,
    id: 'DEALER',
    kind: 'AGENT',
    name: 'Street dealers',
    economyId: _us,
    cash: 60000000 * _k,
  );
  for (final id in ['MBS:EQ', 'MBS:MEZZ', 'MBS:SNR']) {
    giveUnits(w, mm, id, 100000 * _k, 100);
  }
  giveUnits(w, mm, leh.equityId, 200000 * _k);
  giveUnits(w, mm, aig.equityId, 200000 * _k);
  MarketMakerQuote mbsQuote(String id) => quote(
    id,
    anchor: 'FAIR',
    fairWeight: 0.3,
    sizePerLevel: 3000 * _k,
    maxInventory: 300000 * _k,
    halfSpreadBps: 30,
    levelStepBps: 50,
  );
  addAgent(
    w,
    mmAgent('MM:DEALER', mm, [
      mbsQuote('MBS:EQ'),
      mbsQuote('MBS:MEZZ'),
      mbsQuote('MBS:SNR'),
      quote(
        leh.equityId,
        anchor: 'FAIR',
        fairWeight: 0.2,
        sizePerLevel: 2000 * _k,
        maxInventory: 400000 * _k,
      ),
      quote(
        aig.equityId,
        anchor: 'FAIR',
        fairWeight: 0.2,
        sizePerLevel: 2000 * _k,
        maxInventory: 400000 * _k,
      ),
    ]),
  );

  // Real-money MBS buyers that dump paper as expected losses mount.
  final pim = addEntity(
    w,
    id: 'PIMCO',
    kind: 'AGENT',
    name: 'Bond fund',
    economyId: _us,
    cash: 40000000 * _k,
  );
  for (final id in ['MBS:MEZZ', 'MBS:SNR']) {
    giveUnits(w, pim, id, 100000 * _k, 100);
  }
  addAgent(
    w,
    valueAgent('VF:PIMCO', pim, [
      for (final id in ['MBS:EQ', 'MBS:MEZZ', 'MBS:SNR'])
        target(
          id,
          model: 'MBS',
          maxPosition: 150000 * _k,
          beliefNoise: 0.01,
          threshold: 0.02,
          clip: 5000 * _k,
        ),
    ]),
  );

  // Paulson: naked CDS on Lehman (no bonds held).
  final pau = addEntity(
    w,
    id: 'PAULSON',
    kind: 'AGENT',
    name: 'Paulson & Co',
    economyId: _us,
    cash: 10000000 * _k,
  );
  final paulson = valueAgent('VF:PAULSON', pau, []);
  if (paulson is FundamentalValueFundState) {
    paulson.cdsStrategy.add(
      CdsStrategyLeg(
        referenceCompanyId: leh.id,
        notional: 50000000 * _k,
        maxSpreadBps: 5000,
        bought: false,
      ),
    );
  }
  addAgent(w, paulson);

  addAgent(
    w,
    bankAgent(
      'BANK:LEH',
      leh.accountId,
      leh.id,
      callLoansBelowConfidence: 0.6,
      fireSaleClip: 20000 * _k,
    ),
  );

  schedule(
    w,
    8,
    SetPolicyAction(economyId: _us, mode: 'MANUAL', rate: 0.07),
    'Fed keeps tightening to cool housing',
  );
  schedule(
    w,
    40,
    PropertyShockAction(economyId: _us, momentum: -0.25),
    'Case-Shiller turns negative; teaser rates reset',
  );
  schedule(
    w,
    200,
    SetPolicyAction(economyId: _us, mode: 'TAYLOR'),
    'Fed pivots to emergency cuts',
  );
  return w;
}

final ScenarioDef subprime2008 = ScenarioDef(
  id: 'subprime-2008',
  name: '2008 Subprime & CDS Contagion',
  year: 2007,
  description:
      'Teaser-rate subprime loans sit in AAA-rated MBS on a 25:1 levered '
      'bank. Rate hikes and falling house prices trigger defaults, '
      'downgrades, a bank failure and CDS payouts.',
  durationTicks: 480,
  objectives: [
    ScenarioObjective(
      id: 'defaults',
      description: 'Variable-rate mortgage defaults',
      counter: 'mortgageDefaults',
      threshold: 0,
    ),
    ScenarioObjective(
      id: 'downgrades',
      description: 'MBS / bank downgrades',
      counter: 'ratingDowngrades',
      threshold: 2,
    ),
    ScenarioObjective(
      id: 'bankFailure',
      description: 'Over-leveraged bank goes bankrupt',
      counter: 'bankruptcies',
      threshold: 0,
    ),
    ScenarioObjective(
      id: 'cds',
      description: 'Naked CDS holders paid Par \u2212 Recovery',
      counter: 'cdsPayouts',
      threshold: 0,
    ),
  ],
  build: _build,
);
