/// 1929 Margin Crash: speculators hold stocks on 10:1 call money from a thinly
/// capitalized bank. Output rolls over, the value funds sell, margin calls
/// cascade through the LOB, call-loan losses erode bank capital and
/// depositors run.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

const String _us = 'US';

/// Real scale: RCA and US Steel have ~50M shares, so the player's \$1M is a
/// drop in the book (it was 1M shares, where \$1M swept 10% of the ask side).
const double _k = 50;

WorldState _build([int? seed]) {
  seed ??= 1929;
  final w = emptyWorld(
    scenarioId: 'crash-1929',
    scenarioName: '1929 Margin Crash',
    startYear: 1929,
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
      gdp: 100000000 * _k,
      inflation: 0.01,
      baseRate: 0.05,
      outputGap: 0.04,
      rateSensitivity: 0.6,
    ),
  );

  final bank = addCompany(
    w,
    CompanyOpts(
      id: 'BUS',
      name: 'Bank of United States',
      ticker: 'BUS',
      kind: 'BANK',
      economyId: _us,
      shares: 100000 * _k,
      price: 40,
      cash: 9000000 * _k,
      rating: 'A',
      bank: CompanyBankOpts(
        deposits: 8000000 * _k,
        minCapitalRatio: 0.06,
        runSpeed: 0.12,
      ),
    ),
  );
  final radio = addCompany(
    w,
    CompanyOpts(
      id: 'RCA',
      name: 'Radio Corporation',
      ticker: 'RCA',
      economyId: _us,
      shares: 1000000 * _k,
      price: 160,
      cash: 5000000 * _k,
      operatingAssets: 100000000 * _k,
      revenue: 100000000 * _k,
      ebitdaMargin: 0.22,
      revenueGrowth: 0.02,
      gdpBeta: 2.5,
      maxShortInterest: 0.3,
    ),
  );
  final steel = addCompany(
    w,
    CompanyOpts(
      id: 'USS',
      name: 'United States Steel',
      ticker: 'USS',
      economyId: _us,
      shares: 1000000 * _k,
      price: 112,
      cash: 8000000 * _k,
      operatingAssets: 120000000 * _k,
      revenue: 90000000 * _k,
      ebitdaMargin: 0.2,
      gdpBeta: 2,
      maxShortInterest: 0.3,
    ),
  );
  final tickers = [radio.equityId, steel.equityId];
  final margin = MarginPatch(
    initialRatio: 0.1,
    maintenanceRatio: 0.06,
    creditSpread: 0.02,
    borrowSpread: 0.01,
    lenderBankCompanyId: bank.id,
  );

  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: _us,
    cash: 1000000,
    margin: margin,
  );

  // Call-money pools: 10:1 leveraged, passive until the margin engine forces
  // them out.
  for (var i = 0; i < 6; i++) {
    final acc = addEntity(
      w,
      id: 'POOL$i',
      kind: 'AGENT',
      name: 'Speculator pool ${i + 1}',
      economyId: _us,
      cash: 0,
      margin: margin,
    );
    final tk = tickers[i % 2];
    final px = w.instruments[tk]!.referencePrice;
    final qty = (3000 + 500 * i) * _k;
    giveUnits(w, acc, tk, qty, px);
    // 12% equity, just above the 10% initial ratio
    w.accounts[acc]!.cash = -qty * px * 0.88;
  }

  // Market makers (specialists).
  final mm = addEntity(
    w,
    id: 'SPEC',
    kind: 'AGENT',
    name: 'NYSE Specialists',
    economyId: _us,
    cash: 20000000 * _k,
  );
  for (final tk in tickers) {
    giveUnits(w, mm, tk, 30000 * _k);
  }
  addAgent(
    w,
    mmAgent('MM:SPEC', mm, [
      for (final t in tickers)
        quote(
          t,
          sizePerLevel: 150 * _k,
          maxInventory: 60000 * _k,
          inventorySkew: 0.04,
          halfSpreadBps: 15,
          levelStepBps: 40,
        ),
    ]),
  );

  // Value investors: think stocks are 2x fair, will sell (and short) on
  // deteriorating earnings.
  final vf = addEntity(
    w,
    id: 'VALUE',
    kind: 'AGENT',
    name: 'Value trust',
    economyId: _us,
    cash: 10000000 * _k,
    margin: const MarginPatch(
      initialRatio: 0.5,
      maintenanceRatio: 0.3,
      creditSpread: 0.02,
      borrowSpread: 0.01,
      lenderBankCompanyId: null,
    ),
  );
  for (final tk in tickers) {
    giveUnits(w, vf, tk, 8000 * _k);
  }
  addAgent(
    w,
    valueAgent('VF:VALUE', vf, [
      for (final t in tickers)
        target(
          t,
          maxPosition: 8000 * _k,
          minPosition: -4000 * _k,
          threshold: 0.1,
          clip: 200 * _k,
          aggressiveness: 0.1,
        ),
    ]),
  );

  // Retail crowd on margin (momentum + hype).
  final crowd = addEntity(
    w,
    id: 'CROWD',
    kind: 'AGENT',
    name: 'Shoeshine boys',
    economyId: _us,
    cash: 3000000 * _k,
    margin: margin,
  );
  const crowdId = 'MOM:CROWD';
  addAgent(
    w,
    momentumAgent(
      crowdId,
      crowd,
      tickers,
      hype: 0.8,
      hypeDecayPerDay: 0.08,
      clip: 80 * _k,
      maxPosition: 20000 * _k,
      trailingStop: 0.12,
    ),
  );

  addAgent(
    w,
    bankAgent(
      'BANK:BUS',
      bank.accountId,
      bank.id,
      callLoansBelowConfidence: 0.8,
      calledMaintenanceRatio: 0.25,
      fireSaleClip: 300 * _k,
    ),
  );

  schedule(
    w,
    8,
    NewsAction(headline: 'Permanently high plateau, says Professor Fisher'),
    'Stocks have reached a permanently high plateau',
  );
  schedule(
    w,
    96,
    DemandShockAction(economyId: _us, value: -0.35),
    'Industrial production rolls over; car loadings fall',
  );
  schedule(
    w,
    120,
    RevenueShockAction(companyIds: [radio.id, steel.id], factor: 0.7),
    'Black Thursday: earnings warnings across the board',
  );
  schedule(w, 120, HypeAction(agentIds: [crowdId], value: 0));
  schedule(
    w,
    128,
    MarginTermsAction(
      accountIds: [
        for (final a in w.accounts.keys)
          if (a.startsWith('ACC:POOL')) a,
      ],
      maintenanceRatio: 0.1,
    ),
    'Brokers raise margin requirements',
  );
  return w;
}

final ScenarioDef crash1929 = ScenarioDef(
  id: 'crash-1929',
  name: '1929 Margin Crash',
  year: 1929,
  description:
      'Brokers lend 90% of stock purchases on call money. Output rolls over, '
      'value funds sell, call loans are pulled and margin calls cascade into '
      'a bank run.',
  durationTicks: 480,
  objectives: [
    ScenarioObjective(
      id: 'marginCalls',
      description: 'Cascading margin calls',
      counter: 'marginCalls',
      threshold: 3,
    ),
    ScenarioObjective(
      id: 'forcedSales',
      description: 'Forced MARKET liquidations on the LOB',
      counter: 'forcedLiquidations',
      threshold: 5,
    ),
    ScenarioObjective(
      id: 'bankRun',
      description: 'Run on the call-money bank',
      counter: 'bankRuns',
      threshold: 0,
    ),
  ],
  build: _build,
);
