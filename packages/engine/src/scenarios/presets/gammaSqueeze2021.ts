/**
 * 2021 Gamma Squeeze. A struggling retailer is >100% shorted. A hyped retail
 * crowd buys short-dated OTM calls; the options dealer (OptionsDeltaHedger)
 * keeps Held_Shares = −Net_Option_Delta and buys stock as delta and gamma
 * rise, pushing S up, which raises delta further and margin-calls the shorts,
 * whose forced MARKET buy-ins add fuel.
 */
import { addAgent, addCompany, addEconomy, addEntity, emptyWorld, giveUnits } from '../builder';
import { hedgerAgent, mmAgent, momentumAgent, quote, schedule, target, valueAgent, type ScenarioDef } from '../schema';

const US = 'US';
/** Real scale: GameStop had ~50M shares in float, so the player's $500K is a
 *  drop in the book; the squeeze comes from the shorts and dealers, not you. */
const K = 50;

export const gammaSqueeze2021: ScenarioDef = {
  id: 'gamma-squeeze-2021',
  name: '2021 Gamma Squeeze',
  year: 2021,
  description:
    'Short interest is 140% of float. Retail buys weekly OTM calls, dealers delta-hedge by buying shares, and the short hedge funds are margin-called into a squeeze.',
  durationTicks: 240,
  objectives: [
    { id: 'hedging', description: 'Dealer delta-hedge buying of the underlying', counter: 'hedgeSharesBought', threshold: 0 },
    { id: 'shortsCalled', description: 'Short sellers margin-called', counter: 'marginCalls', threshold: 0 },
  ],
  build(seed = 2021) {
    const w = emptyWorld({ scenarioId: 'gamma-squeeze-2021', scenarioName: '2021 Gamma Squeeze', startYear: 2021, seed, durationTicks: 240, numeraire: 'USD' });
    addEconomy(w, { id: US, name: 'United States', currency: 'USD', isNumeraire: true, gdp: 1_000_000_000 * K, inflation: 0.014, baseRate: 0.001, outputGap: -0.02 });
    const gme = addCompany(w, {
      id: 'GME',
      name: 'GameStop',
      ticker: 'GME',
      economyId: US,
      shares: 1_000_000 * K,
      floatShares: 1_000_000 * K,
      price: 20,
      cash: 5_000_000 * K,
      operatingAssets: 20_000_000 * K,
      revenue: 50_000_000 * K,
      ebitdaMargin: 0.02,
      revenueGrowth: -0.05,
      maxShortInterest: 1.6,
      borrowSpread: 0.2,
    });
    const EQ = gme.equityId;
    w.vols[EQ] = { underlyingId: EQ, baseVol: 0.8, volPerContract: 0.00002 / K, maxVol: 4, halfSpreadVol: 0.05, realizedVol: 0.8 };
    const shortMargin = { initialRatio: 0.5, maintenanceRatio: 0.3, creditSpread: 0.01, borrowSpread: 0.05, lenderBankCompanyId: null };

    addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'You', economyId: US, cash: 500_000, margin: { ...shortMargin, initialRatio: 0.5, maintenanceRatio: 0.25 } });

    // Short hedge funds: 1.4M shares short (140% of float), cash = short proceeds + collateral.
    const shorts: Array<[string, number]> = [['MELVIN', 700_000 * K], ['CITRON', 400_000 * K], ['MAPLE', 300_000 * K]];
    for (const [id, qty] of shorts) {
      const acc = addEntity(w, { id, kind: 'AGENT', name: `${id[0]}${id.slice(1).toLowerCase()} Capital`, economyId: US, cash: qty * 20 * 1.6, margin: shortMargin });
      giveUnits(w, acc, EQ, -qty, 20);
    }

    // Exchange market maker (thin book).
    const mm = addEntity(w, { id: 'CITADEL', kind: 'AGENT', name: 'Equity market maker', economyId: US, cash: 20_000_000 * K, margin: shortMargin });
    giveUnits(w, mm, EQ, 100_000 * K, 20);
    // A cash-only liquidity provider (no margin, so it can never be margin-called or short): wider quotes, but the book always has a bid.
    const lp = addEntity(w, { id: 'VIRTU', kind: 'AGENT', name: 'Cash liquidity provider', economyId: US, cash: 30_000_000 * K });
    addAgent(w, mmAgent('MM:LP', lp, [quote(EQ, { sizePerLevel: 1000 * K, levels: 4, maxInventory: 150_000 * K, halfSpreadBps: 150, levelStepBps: 100, inventorySkew: 0.05 })]));
    addAgent(w, mmAgent('MM:EQ', mm, [quote(EQ, { sizePerLevel: 1500 * K, levels: 6, maxInventory: 200_000 * K, halfSpreadBps: 20, levelStepBps: 60, inventorySkew: 0.08 })]));

    // Options dealer / delta hedger: writes the calls and hedges in the underlying.
    const dealer = addEntity(w, { id: 'DEALER', kind: 'AGENT', name: 'Options dealer', economyId: US, cash: 60_000_000 * K, margin: { ...shortMargin, initialRatio: 0.1, maintenanceRatio: 0.02 } });
    addAgent(w, hedgerAgent('HEDGE:DEALER', dealer, [EQ], 20_000 * K));

    // Value fund believes fair ~ $18 and leans against the rally (supplies shares).
    const vf = addEntity(w, { id: 'VALUE', kind: 'AGENT', name: 'Value fund', economyId: US, cash: 5_000_000 * K });
    giveUnits(w, vf, EQ, 150_000 * K, 20);
    addAgent(w, valueAgent('VF:VALUE', vf, [target(EQ, { model: 'FIXED', fixedValue: 18, maxPosition: 150_000 * K, minPosition: 0, clip: 2000 * K, threshold: 0.1 })]));

    // WallStreetBets: momentum crowd + OTM call buying when hyped.
    const wsb = addEntity(w, { id: 'WSB', kind: 'AGENT', name: 'WallStreetBets', economyId: US, cash: 15_000_000 * K });
    const wsbId = 'MOM:WSB';
    addAgent(w, momentumAgent(wsbId, wsb, [EQ], {
      clip: 3000 * K,
      maxPosition: 300_000 * K,
      entryThreshold: 0.01,
      trailingStop: 0.4,
      hype: 0,
      hypeDecayPerDay: 0.02,
      callBuying: { moneyness: 1.3, expiryOffsetTicks: 40, contractsPerTick: 300 * K, maxContracts: 12_000 * K },
    }));

    schedule(w, 16, { type: 'NEWS', headline: 'Short interest hits 140% of float' }, 'Short interest hits 140% of float');
    schedule(w, 24, { type: 'HYPE', agentIds: [wsbId], value: 1 }, 'r/WallStreetBets: "GME to the moon"');
    schedule(w, 120, { type: 'HYPE', agentIds: [wsbId], value: 1 }, 'Musk tweets "Gamestonk!!"');
    return w;
  },
};
