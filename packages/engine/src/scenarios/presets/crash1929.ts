/**
 * 1929 Margin Crash: speculators hold stocks on 10:1 call money from a thinly
 * capitalized bank. Output rolls over, the value funds sell, margin calls
 * cascade through the LOB, call-loan losses erode bank capital and depositors run.
 */
import { addAgent, addCompany, addEconomy, addEntity, emptyWorld, giveUnits } from '../builder';
import { bankAgent, mmAgent, momentumAgent, quote, schedule, target, valueAgent, type ScenarioDef } from '../schema';

const US = 'US';
/** Real scale: RCA and US Steel have ~50M shares, so the player's $1M is a
 *  drop in the book (it was 1M shares, where $1M swept 10% of the ask side). */
const K = 50;

export const crash1929: ScenarioDef = {
  id: 'crash-1929',
  name: '1929 Margin Crash',
  year: 1929,
  description:
    'Brokers lend 90% of stock purchases on call money. Output rolls over, value funds sell, call loans are pulled and margin calls cascade into a bank run.',
  durationTicks: 480,
  objectives: [
    { id: 'marginCalls', description: 'Cascading margin calls', counter: 'marginCalls', threshold: 3 },
    { id: 'forcedSales', description: 'Forced MARKET liquidations on the LOB', counter: 'forcedLiquidations', threshold: 5 },
    { id: 'bankRun', description: 'Run on the call-money bank', counter: 'bankRuns', threshold: 0 },
  ],
  build(seed = 1929) {
    const w = emptyWorld({ scenarioId: 'crash-1929', scenarioName: '1929 Margin Crash', startYear: 1929, seed, durationTicks: 480, numeraire: 'USD' });
    addEconomy(w, { id: US, name: 'United States', currency: 'USD', isNumeraire: true, gdp: 100_000_000 * K, inflation: 0.01, baseRate: 0.05, outputGap: 0.04, rateSensitivity: 0.6 });

    const bank = addCompany(w, {
      id: 'BUS',
      name: 'Bank of United States',
      ticker: 'BUS',
      kind: 'BANK',
      economyId: US,
      shares: 100_000 * K,
      price: 40,
      cash: 9_000_000 * K,
      rating: 'A',
      bank: { deposits: 8_000_000 * K, minCapitalRatio: 0.06, runSpeed: 0.12 },
    });
    const radio = addCompany(w, {
      id: 'RCA',
      name: 'Radio Corporation',
      ticker: 'RCA',
      economyId: US,
      shares: 1_000_000 * K,
      price: 160,
      cash: 5_000_000 * K,
      operatingAssets: 100_000_000 * K,
      revenue: 100_000_000 * K,
      ebitdaMargin: 0.22,
      revenueGrowth: 0.02,
      gdpBeta: 2.5,
      maxShortInterest: 0.3,
    });
    const steel = addCompany(w, {
      id: 'USS',
      name: 'United States Steel',
      ticker: 'USS',
      economyId: US,
      shares: 1_000_000 * K,
      price: 112,
      cash: 8_000_000 * K,
      operatingAssets: 120_000_000 * K,
      revenue: 90_000_000 * K,
      ebitdaMargin: 0.2,
      gdpBeta: 2,
      maxShortInterest: 0.3,
    });
    const tickers = [radio.equityId, steel.equityId];
    const margin = { initialRatio: 0.1, maintenanceRatio: 0.06, creditSpread: 0.02, borrowSpread: 0.01, lenderBankCompanyId: bank.id };

    addEntity(w, { id: 'PLAYER', kind: 'PLAYER', name: 'You', economyId: US, cash: 1_000_000, margin });

    // Call-money pools: 10:1 leveraged, passive until the margin engine forces them out.
    for (let i = 0; i < 6; i++) {
      const acc = addEntity(w, { id: `POOL${i}`, kind: 'AGENT', name: `Speculator pool ${i + 1}`, economyId: US, cash: 0, margin });
      const tk = tickers[i % 2]!;
      const px = w.instruments[tk]!.referencePrice;
      const qty = (3000 + 500 * i) * K;
      giveUnits(w, acc, tk, qty, px);
      w.accounts[acc]!.cash = -qty * px * 0.88; // 12% equity, just above the 10% initial ratio
    }

    // Market makers (specialists).
    const mm = addEntity(w, { id: 'SPEC', kind: 'AGENT', name: 'NYSE Specialists', economyId: US, cash: 20_000_000 * K });
    for (const tk of tickers) giveUnits(w, mm, tk, 30_000 * K);
    addAgent(w, mmAgent('MM:SPEC', mm, tickers.map((t) => quote(t, { sizePerLevel: 150 * K, maxInventory: 60_000 * K, inventorySkew: 0.04, halfSpreadBps: 15, levelStepBps: 40 }))));

    // Value investors: think stocks are 2x fair, will sell (and short) on deteriorating earnings.
    const vf = addEntity(w, { id: 'VALUE', kind: 'AGENT', name: 'Value trust', economyId: US, cash: 10_000_000 * K, margin: { ...margin, lenderBankCompanyId: null, initialRatio: 0.5, maintenanceRatio: 0.3 } });
    for (const tk of tickers) giveUnits(w, vf, tk, 8000 * K);
    addAgent(w, valueAgent('VF:VALUE', vf, tickers.map((t) => target(t, { maxPosition: 8000 * K, minPosition: -4000 * K, threshold: 0.1, clip: 200 * K, aggressiveness: 0.1 }))));

    // Retail crowd on margin (momentum + hype).
    const crowd = addEntity(w, { id: 'CROWD', kind: 'AGENT', name: 'Shoeshine boys', economyId: US, cash: 3_000_000 * K, margin });
    const crowdId = 'MOM:CROWD';
    addAgent(w, momentumAgent(crowdId, crowd, tickers, { hype: 0.8, hypeDecayPerDay: 0.08, clip: 80 * K, maxPosition: 20_000 * K, trailingStop: 0.12 }));

    addAgent(w, bankAgent('BANK:BUS', bank.accountId, bank.id, { callLoansBelowConfidence: 0.8, calledMaintenanceRatio: 0.25, fireSaleClip: 300 * K }));

    schedule(w, 8, { type: 'NEWS', headline: 'Permanently high plateau, says Professor Fisher' }, 'Stocks have reached a permanently high plateau');
    schedule(w, 96, { type: 'DEMAND_SHOCK', economyId: US, value: -0.35 }, 'Industrial production rolls over; car loadings fall');
    schedule(w, 120, { type: 'REVENUE_SHOCK', companyIds: [radio.id, steel.id], factor: 0.7 }, 'Black Thursday: earnings warnings across the board');
    schedule(w, 120, { type: 'HYPE', agentIds: [crowdId], value: 0 });
    schedule(w, 128, { type: 'MARGIN_TERMS', accountIds: Object.keys(w.accounts).filter((a) => a.startsWith('ACC:POOL')), maintenanceRatio: 0.1 }, 'Brokers raise margin requirements');
    return w;
  },
};
