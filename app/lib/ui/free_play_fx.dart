/// Free play's currency markets: a floating major against the home currency
/// and Ostland's soft peg (finite reserves, the same generic peg / defense /
/// snap engine as 1992). Short the peg on margin and you pay Ostland's base
/// rate while the proceeds earn yours; drain the reserves and it snaps.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

/// A floating major: (currency, economy name, price in home currency).
typedef FreeMajor = (String, String, double);

/// Real scale: interbank dealers quote 100M of the major a level, Ostland
/// holds billions in reserves; the player's 1M barely shows in the book.
const double _k = 20;

/// Adds the two currencies, their dealers and the traders who move them.
/// [scale] is the home currency's size (prices scale with it).
void addFreeFx(
  WorldState w,
  String homeId,
  FreeMajor major,
  double baseRate,
  double scale,
) {
  final (cur, name, rate) = major;
  addEconomy(
    w,
    EconomyOpts(
      id: 'FX-$cur',
      name: name,
      currency: cur,
      gdp: 20000000000 * _k,
      baseRate: baseRate + 0.005,
      fx: _fx('FREE_FLOATING', '$cur${w.numeraire}', rate, rate, 0, 0),
    ),
  );
  final peg = 0.5 * scale;
  addEconomy(
    w,
    EconomyOpts(
      id: 'OST',
      name: 'Ostland',
      currency: 'OSK',
      gdp: 2000000000 * _k,
      inflation: 0.06,
      baseRate: baseRate + 0.03,
      outputGap: -0.01,
      demandShock: -0.01,
      rateSensitivity: 1.2,
      fx: _fx(
        'PEGGED',
        'OSK${w.numeraire}',
        peg,
        peg * 0.85,
        250e6 * scale * _k,
        2000000000 * _k,
      ),
    ),
  );
  addAgent(w, cbDeskAgent('OST'));
  const credit = MarginPatch(
    initialRatio: 0.1,
    maintenanceRatio: 0.05,
    creditSpread: 0.01,
    borrowSpread: 0.005,
    lenderBankCompanyId: null,
  );
  final mm = addEntity(
    w,
    id: 'FXMM',
    kind: 'AGENT',
    name: 'Interbank FX dealers',
    economyId: homeId,
    cash: 2e9 * scale * _k,
    // Dealers run two-way books on credit: sold out of OSK, they go short
    // and keep offering it instead of leaving only bids.
    margin: credit,
  );
  giveUnits(w, mm, 'FX:$cur', 50000000 * _k, rate);
  giveUnits(w, mm, 'FX:OSK', 20000000 * _k, peg);
  addAgent(
    w,
    mmAgent('MM:FX', mm, [
      quote(
        'FX:$cur',
        sizePerLevel: 5000000 * _k,
        maxInventory: 200000000 * _k,
        halfSpreadBps: 1,
        levelStepBps: 2,
        inventorySkew: 0.01,
      ),
      quote(
        'FX:OSK',
        sizePerLevel: 2000000 * _k,
        maxInventory: 400000000 * _k,
        halfSpreadBps: 5,
        levelStepBps: 10,
        inventorySkew: 0.15,
        anchor: 'FAIR',
        fairWeight: 0.5,
      ),
    ]),
  );
  // A macro fund that reads Ostland as 15% overvalued and slowly sells it.
  final macro = addEntity(
    w,
    id: 'MACRO',
    kind: 'AGENT',
    name: 'Global macro fund',
    economyId: homeId,
    cash: 60e6 * scale * _k,
    margin: credit,
  );
  addAgent(
    w,
    valueAgent('VF:MACRO', macro, [
      target(
        'FX:OSK',
        model: 'FIXED',
        fixedValue: peg * 0.85,
        beliefNoise: 0.01,
        maxPosition: 0,
        minPosition: -640000000 * _k,
        threshold: 0.05,
        aggressiveness: 0.01,
        clip: 3000000 * _k,
      ),
      target(
        'FX:$cur',
        model: 'FAIR',
        beliefNoise: 0.02,
        maxPosition: 20000000 * _k,
        minPosition: -20000000 * _k,
        threshold: 0.03,
        aggressiveness: 0.05,
        clip: 1000000 * _k,
      ),
    ]),
  );
  final specs = addEntity(
    w,
    id: 'SPECS',
    kind: 'AGENT',
    name: 'Currency speculators',
    economyId: homeId,
    cash: 20e6 * scale * _k,
    margin: credit,
  );
  addAgent(
    w,
    momentumAgent(
      'MOM:SPECS',
      specs,
      ['FX:$cur', 'FX:OSK'],
      allowShort: true,
      entryThreshold: 0.004,
      clip: 1000000 * _k,
      maxPosition: 100000000 * _k,
      lookbackTicks: 24,
      trailingStop: 0.5,
    ),
  );
  // Trade and tourism flow: the major changes hands every day.
  final flow = addEntity(
    w,
    id: 'FXFLOW',
    kind: 'AGENT',
    name: 'Importers and exporters',
    economyId: homeId,
    cash: 50e6 * scale * _k,
  );
  giveUnits(w, flow, 'FX:$cur', 10000000 * _k, rate);
  addAgent(
    w,
    noiseAgent(
      'NOISE:FXFLOW',
      flow,
      ['FX:$cur'],
      orderProbability: 0.6,
      clip: 500000 * _k,
      maxDeviation: 5000000 * _k,
    ),
  );
}

EconomyFxOpts _fx(
  String regime,
  String symbol,
  double peg,
  double ppp,
  double reserves,
  double m0,
) => EconomyFxOpts(
  regime: regime,
  pegRate: peg,
  floorPrice: peg * 0.98,
  ceilingPrice: peg * 1.02,
  reserves: reserves,
  m0Supply: m0 > 0 ? m0 : 1e12,
  defenseTriggerReserveFraction: 0.5,
  defenseRate: 0.25,
  painThresholdOutputGap: -0.04,
  maxDefenseTicks: 80,
  defenseClipNotional: reserves / 15,
  symbol: symbol,
  pppFairValue: ppp,
);
