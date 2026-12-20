/**
 * 1992 Black Wednesday: GBP pegged to DEM inside the ERM with fractional reserves.
 * Macro funds borrow GBP on variable-rate credit (r_base(GBP) + spread), sell it
 * into the Bank of England's floor bid, and earn DEM interest on the proceeds.
 * When reserves fall below the trigger the BoE hikes to 15%: variable-rate UK
 * mortgages reset, defaults spike, the output gap collapses, the hike is
 * abandoned, reserves hit zero and the peg snaps to FREE_FLOATING.
 */
import { addAgent, addEconomy, addEntity, emptyWorld, giveUnits } from '../builder';
import { cbDeskAgent, mmAgent, momentumAgent, quote, schedule, target, valueAgent, type ScenarioDef } from '../schema';

const DE = 'DE';
const UK = 'UK';
const GBP = 'FX:GBP';

export const blackWednesday1992: ScenarioDef = {
  id: 'black-wednesday-1992',
  name: '1992 Black Wednesday',
  year: 1992,
  description:
    'Sterling is pegged at 2.95 DEM with a 2.778 floor. Short sellers borrow GBP, sell into the Bank of England bid and drain reserves; the defensive hike crushes UK mortgages until the peg snaps.',
  durationTicks: 320,
  objectives: [
    { id: 'pegSnap', description: 'GBP peg snaps to free floating', counter: 'pegSnaps', threshold: 0 },
    { id: 'mortgagePain', description: 'Variable-rate mortgage defaults spike', counter: 'mortgageDefaults', threshold: 0 },
  ],
  build(seed = 1992) {
    const w = emptyWorld({ scenarioId: 'black-wednesday-1992', scenarioName: '1992 Black Wednesday', startYear: 1992, seed, durationTicks: 320, numeraire: 'DEM' });
    addEconomy(w, { id: DE, name: 'Germany', currency: 'DEM', isNumeraire: true, gdp: 400_000_000_000, inflation: 0.04, baseRate: 0.0975, rateSensitivity: 0.4 });
    addEconomy(w, {
      id: UK,
      name: 'United Kingdom',
      currency: 'GBP',
      gdp: 300_000_000_000,
      inflation: 0.037,
      baseRate: 0.1,
      outputGap: -0.01,
      rateSensitivity: 1.6,
      demandShock: -0.02,
      fx: {
        regime: 'PEGGED',
        pegRate: 2.95,
        floorPrice: 2.778,
        ceilingPrice: 3.13,
        reserves: 20_000_000_000,
        m0Supply: 24_000_000_000,
        defenseTriggerReserveFraction: 0.55,
        defenseRate: 0.15,
        painThresholdOutputGap: -0.035,
        maxDefenseTicks: 64,
        defenseClipNotional: 800_000_000,
        symbol: 'GBPDEM',
        pppFairValue: 2.45,
      },
    });
    addAgent(w, cbDeskAgent(UK));

    // UK housing: 90% variable-rate mortgages repricing off r_base(GBP).
    w.propertyMarkets[UK] = { economyId: UK, priceIndex: 100, initialPriceIndex: 100, rentalYield: 0.06, momentum: -0.02, foreclosureOverhang: 0, transactionCost: 0.03 };
    w.mortgagePools['POOL:UK'] = {
      id: 'POOL:UK',
      name: 'UK variable-rate mortgages',
      economyId: UK,
      originalPrincipal: 80_000_000_000,
      principal: 80_000_000_000,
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
      holderAccountId: null,
    };

    const credit = { initialRatio: 0.1, maintenanceRatio: 0.05, creditSpread: 0.01, borrowSpread: 0.005, lenderBankCompanyId: null };
    addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'You', economyId: DE, cash: 5_000_000, margin: credit });

    // Interbank FX dealers.
    const mm = addEntity(w, { id: 'FXMM', kind: 'AGENT', name: 'Interbank FX dealers', economyId: DE, cash: 6_000_000_000 });
    giveUnits(w, mm, GBP, 800_000_000, 2.95);
    addAgent(w, mmAgent('MM:FX', mm, [quote(GBP, { sizePerLevel: 30_000_000, maxInventory: 1_200_000_000, inventorySkew: 0.01, halfSpreadBps: 5, levelStepBps: 10 })]));

    // Macro fund: GBP is overvalued vs PPP → borrow GBP and sell it into the floor.
    const qf = addEntity(w, { id: 'QUANTUM', kind: 'AGENT', name: 'Quantum macro fund', economyId: DE, cash: 1_600_000_000, margin: credit });
    const qfTarget = target(GBP, { model: 'FIXED', fixedValue: 2.45, beliefNoise: 0.01, maxPosition: 0, minPosition: -8_000_000_000, threshold: 0.04, aggressiveness: 0.05, clip: 120_000_000 });
    addAgent(w, valueAgent('VF:QUANTUM', qf, [qfTarget]));

    // Copy-cat speculators pile in once sterling sags.
    const crowd = addEntity(w, { id: 'SPECS', kind: 'AGENT', name: 'Currency speculators', economyId: DE, cash: 1_200_000_000, margin: credit });
    addAgent(w, momentumAgent('MOM:SPECS', crowd, [GBP], { allowShort: true, entryThreshold: 0.004, clip: 60_000_000, maxPosition: 3_000_000_000, lookbackTicks: 24, trailingStop: 0.5 }));

    schedule(w, 4, { type: 'NEWS', headline: 'Bundesbank refuses to cut rates; ERM tensions rise' }, 'Bundesbank holds at 9.75%');
    schedule(w, 40, { type: 'NEWS', headline: 'Lamont: sterling will stay in the ERM' }, 'Chancellor pledges to defend sterling');
    return w;
  },
};
