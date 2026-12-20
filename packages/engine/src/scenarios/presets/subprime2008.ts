/**
 * 2008 Subprime / CDS contagion. Variable-rate subprime mortgages are pooled
 * into tranched MBS held by a thinly capitalized, wholesale-funded bank. The
 * Fed tightens and house prices roll over; payment shock + negative equity
 * drive defaults, losses climb the tranche stack, MBS are downgraded
 * AAA → D, the bank fails, and naked CDS buyers collect Par − Recovery.
 */
import type { MbsInstrument } from '../../core/types';
import { addAgent, addCompany, addEconomy, addEntity, addInstrument, emptyWorld, giveUnits, instBase } from '../builder';
import { bankAgent, mmAgent, quote, schedule, target, valueAgent, type ScenarioDef } from '../schema';

const US = 'US';
/** Real scale: the pool, Lehman, the dealers and the bond funds are 100x what
 *  they were, so the player's $5M trades in a market of billions. */
const K = 100;
const POOL = 'POOL:SUB';

function tranche(id: string, symbol: string, attachment: number, detachment: number, poolFace: number, rating: MbsInstrument['rating']): MbsInstrument {
  const units = ((detachment - attachment) * poolFace) / 100;
  return {
    ...instBase(id, 'MBS', symbol, `${symbol} (${attachment * 100}-${detachment * 100}%)`, US, 0.01, 100),
    kind: 'MBS',
    poolId: POOL,
    attachment,
    detachment,
    unitsOutstanding: units,
    faceAtIssue: 100,
    currentFace: 100,
    couponSpread: rating === 'AAA' ? 0.004 : rating === 'A' ? 0.015 : 0.05,
    rating,
    initialRating: rating,
  };
}

export const subprime2008: ScenarioDef = {
  id: 'subprime-2008',
  name: '2008 Subprime & CDS Contagion',
  year: 2007,
  description:
    'Teaser-rate subprime loans sit in AAA-rated MBS on a 25:1 levered bank. Rate hikes and falling house prices trigger defaults, downgrades, a bank failure and CDS payouts.',
  durationTicks: 480,
  objectives: [
    { id: 'defaults', description: 'Variable-rate mortgage defaults', counter: 'mortgageDefaults', threshold: 0 },
    { id: 'downgrades', description: 'MBS / bank downgrades', counter: 'ratingDowngrades', threshold: 2 },
    { id: 'bankFailure', description: 'Over-leveraged bank goes bankrupt', counter: 'bankruptcies', threshold: 0 },
    { id: 'cds', description: 'Naked CDS holders paid Par − Recovery', counter: 'cdsPayouts', threshold: 0 },
  ],
  build(seed = 2008) {
    const w = emptyWorld({ scenarioId: 'subprime-2008', scenarioName: '2008 Subprime & CDS Contagion', startYear: 2007, seed, durationTicks: 480, numeraire: 'USD' });
    addEconomy(w, { id: US, name: 'United States', currency: 'USD', isNumeraire: true, gdp: 1_000_000_000 * K, inflation: 0.03, baseRate: 0.045, outputGap: 0.01, rateSensitivity: 0.6 });

    w.propertyMarkets[US] = { economyId: US, priceIndex: 100, initialPriceIndex: 100, rentalYield: 0.035, momentum: 0.05, foreclosureOverhang: 0, transactionCost: 0.06 };
    const poolFace = 300_000_000 * K;
    w.mortgagePools[POOL] = {
      id: POOL,
      name: 'Subprime 2/28 ARM pool',
      economyId: US,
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
      holderAccountId: null,
    };
    addInstrument(w, tranche('MBS:EQ', 'SUB-E', 0, 0.05, poolFace, 'BB'));
    addInstrument(w, tranche('MBS:MEZZ', 'SUB-M', 0.05, 0.2, poolFace, 'A'));
    addInstrument(w, tranche('MBS:SNR', 'SUB-S', 0.2, 1, poolFace, 'AAA'));

    // Lehman: ~4% capital, funded with deposits + overnight repo, stuffed with MBS.
    const leh = addCompany(w, {
      id: 'LEH',
      name: 'Lehman Brothers',
      ticker: 'LEH',
      kind: 'BANK',
      economyId: US,
      shares: 1_000_000 * K,
      price: 60,
      cash: 36_000_000 * K,
      rating: 'A',
      bank: { deposits: 60_000_000 * K, wholesaleFunding: 150_000_000 * K, minCapitalRatio: 0.04, runSpeed: 0.15 },
    });
    giveUnits(w, leh.accountId, 'MBS:SNR', 1_500_000 * K, 100);
    giveUnits(w, leh.accountId, 'MBS:MEZZ', 400_000 * K, 100);
    const aig = addCompany(w, { id: 'AIG', name: 'AIG Financial Products', ticker: 'AIG', kind: 'INSURER', economyId: US, shares: 1_000_000 * K, price: 70, cash: 80_000_000 * K, rating: 'AAA' });

    addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'You', economyId: US, cash: 5_000_000, margin: { initialRatio: 0.2, maintenanceRatio: 0.1, creditSpread: 0.015, borrowSpread: 0.01, lenderBankCompanyId: null } });

    const mm = addEntity(w, { id: 'DEALER', kind: 'AGENT', name: 'Street dealers', economyId: US, cash: 60_000_000 * K });
    for (const id of ['MBS:EQ', 'MBS:MEZZ', 'MBS:SNR']) giveUnits(w, mm, id, 100_000 * K, 100);
    giveUnits(w, mm, leh.equityId, 200_000 * K);
    giveUnits(w, mm, aig.equityId, 200_000 * K);
    const mbsQuote = (id: string) => quote(id, { anchor: 'FAIR', fairWeight: 0.3, sizePerLevel: 3000 * K, maxInventory: 300_000 * K, halfSpreadBps: 30, levelStepBps: 50 });
    addAgent(w, mmAgent('MM:DEALER', mm, [mbsQuote('MBS:EQ'), mbsQuote('MBS:MEZZ'), mbsQuote('MBS:SNR'), quote(leh.equityId, { anchor: 'FAIR', fairWeight: 0.2, sizePerLevel: 2000 * K, maxInventory: 400_000 * K }), quote(aig.equityId, { anchor: 'FAIR', fairWeight: 0.2, sizePerLevel: 2000 * K, maxInventory: 400_000 * K })]));

    // Real-money MBS buyers that dump paper as expected losses mount.
    const pim = addEntity(w, { id: 'PIMCO', kind: 'AGENT', name: 'Bond fund', economyId: US, cash: 40_000_000 * K });
    for (const id of ['MBS:MEZZ', 'MBS:SNR']) giveUnits(w, pim, id, 100_000 * K, 100);
    addAgent(w, valueAgent('VF:PIMCO', pim, ['MBS:EQ', 'MBS:MEZZ', 'MBS:SNR'].map((id) => target(id, { model: 'MBS', maxPosition: 150_000 * K, beliefNoise: 0.01, threshold: 0.02, clip: 5000 * K }))));

    // Paulson: naked CDS on Lehman (no bonds held).
    const pau = addEntity(w, { id: 'PAULSON', kind: 'AGENT', name: 'Paulson & Co', economyId: US, cash: 10_000_000 * K });
    const paulson = valueAgent('VF:PAULSON', pau, []);
    if (paulson.kind === 'FundamentalValueFund') paulson.cdsStrategy.push({ referenceCompanyId: leh.id, notional: 50_000_000 * K, maxSpreadBps: 5000, bought: false });
    addAgent(w, paulson);

    addAgent(w, bankAgent('BANK:LEH', leh.accountId, leh.id, { callLoansBelowConfidence: 0.6, fireSaleClip: 20_000 * K }));

    schedule(w, 8, { type: 'SET_POLICY', economyId: US, mode: 'MANUAL', rate: 0.07 }, 'Fed keeps tightening to cool housing');
    schedule(w, 40, { type: 'PROPERTY_SHOCK', economyId: US, momentum: -0.25 }, 'Case-Shiller turns negative; teaser rates reset');
    schedule(w, 200, { type: 'SET_POLICY', economyId: US, mode: 'TAYLOR' }, 'Fed pivots to emergency cuts');
    return w;
  },
};
