/// Free play: pick a country and trade its market with no crisis scripted
/// and no milestones. Built from the same scenario builders as the presets
/// (app-only: not part of the TypeScript trace fixtures).
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/schema.dart';
import 'package:margin_call/ui/free_play_fx.dart';

/// A country to play in: its economy and three listed companies.
class FreeCountry {
  const FreeCountry({
    required this.id,
    required this.name,
    required this.currency,
    required this.baseRate,
    required this.inflation,
    required this.bank,
    required this.companies,
    required this.major,
  });
  final String id;
  final String name;
  final String currency;
  final double baseRate;
  final double inflation;

  /// (ticker, name) of the listed bank.
  final (String, String) bank;

  /// (ticker, name, price) of the two listed operating companies.
  final List<(String, String, double)> companies;

  /// The floating major traded against the home currency.
  final FreeMajor major;
}

const freeCountries = <FreeCountry>[
  FreeCountry(
    id: 'US',
    name: 'United States',
    currency: 'USD',
    baseRate: 0.045,
    inflation: 0.025,
    bank: ('FNB', 'First National Bank'),
    companies: [
      ('ACME', 'Acme Industries', 80),
      ('NOVA', 'Nova Technologies', 150),
    ],
    major: ('EUR', 'Euro area', 1.08),
  ),
  FreeCountry(
    id: 'UK',
    name: 'United Kingdom',
    currency: 'GBP',
    baseRate: 0.05,
    inflation: 0.03,
    bank: ('BRIT', 'Britannia Bank'),
    companies: [
      ('THMS', 'Thames Water Works', 40),
      ('ALBN', 'Albion Retail', 25),
    ],
    major: ('USD', 'United States', 0.79),
  ),
  FreeCountry(
    id: 'DE',
    name: 'Germany',
    currency: 'EUR',
    baseRate: 0.035,
    inflation: 0.02,
    bank: ('RHB', 'Rheinbank'),
    companies: [('AUTO', 'Autowerke', 120), ('CHEM', 'Chemie Union', 60)],
    major: ('USD', 'United States', 0.92),
  ),
  FreeCountry(
    id: 'JP',
    name: 'Japan',
    currency: 'JPY',
    baseRate: 0.005,
    inflation: 0.01,
    bank: ('SAKB', 'Sakura Bank'),
    companies: [
      ('KAZE', 'Kaze Motors', 2500),
      ('DENK', 'Denki Electronics', 1800),
    ],
    major: ('USD', 'United States', 150),
  ),
];

/// Real scale: each listed company has 100M shares and the dealers quote
/// 100k a level, so the player's 1M is a small order in a deep book.
const double _k = 100;

/// Free play lasts two years.
const int freePlayTicks = 480;

/// The scenario id of free play in [countryId].
String freePlayId(String countryId) => 'free-$countryId';

/// The country of a free-play id, or null for any other id.
FreeCountry? freePlayCountry(String scenarioId) {
  for (final c in freeCountries) {
    if (freePlayId(c.id) == scenarioId) return c;
  }
  return null;
}

/// A fresh free-play world in [c].
WorldState buildFreePlay(FreeCountry c, [int? seed]) {
  seed ??= 2026;
  final w = emptyWorld(
    scenarioId: freePlayId(c.id),
    scenarioName: 'Free play · ${c.name}',
    startYear: 2026,
    seed: seed,
    durationTicks: freePlayTicks,
    numeraire: c.currency,
  );
  final eco = c.id;
  addEconomy(
    w,
    EconomyOpts(
      id: eco,
      name: c.name,
      currency: c.currency,
      isNumeraire: true,
      gdp: 1000000000 * _k,
      inflation: c.inflation,
      baseRate: c.baseRate,
    ),
  );
  // Prices scale with the currency (a yen share costs ~25x a dollar one).
  final scale = c.companies.first.$3 / 80;
  final (bankTicker, bankName) = c.bank;
  final bank = addCompany(
    w,
    CompanyOpts(
      id: bankTicker,
      name: bankName,
      ticker: bankTicker,
      kind: 'BANK',
      economyId: eco,
      shares: 1000000 * _k,
      price: 30 * scale,
      // Book ~27/share (fair = 1.1x book = the listing price) and fee
      // income covering the deposit interest: worth what it lists at.
      cash: 52000000 * scale * _k,
      operatingAssets: 5000000 * scale * _k,
      revenue: 10000000 * scale * _k,
      gdpBeta: 0.5,
      bank: CompanyBankOpts(deposits: 30000000 * scale * _k),
    ),
  );
  final ops = [
    for (final (ticker, name, price) in c.companies)
      addCompany(
        w,
        CompanyOpts(
          id: ticker,
          name: name,
          ticker: ticker,
          economyId: eco,
          shares: 1000000 * _k,
          price: price,
          cash: price * 50000 * _k,
          operatingAssets: price * 600000 * _k,
          revenue: price * 700000 * _k,
          ebitdaMargin: 0.2,
          gdpBeta: 1.5,
          maxShortInterest: 0.3,
        ),
      ),
  ];
  final tickers = [bank.equityId, for (final o in ops) o.equityId];
  final margin = MarginPatch(
    initialRatio: 0.5,
    maintenanceRatio: 0.25,
    creditSpread: 0.02,
    borrowSpread: 0.01,
    lenderBankCompanyId: bank.id,
  );
  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'You',
    economyId: eco,
    cash: 1000000 * scale,
    margin: margin,
  );

  final mm = addEntity(
    w,
    id: 'MAKER',
    kind: 'AGENT',
    name: 'Market makers',
    economyId: eco,
    cash: 200000000 * scale * _k,
  );
  for (final tk in tickers) {
    giveUnits(w, mm, tk, 50000 * _k);
  }
  addAgent(
    w,
    mmAgent('MM:MAKER', mm, [
      for (final tk in tickers)
        quote(
          tk,
          sizePerLevel: 1000 * _k,
          maxInventory: 100000 * _k,
          inventorySkew: 0.03,
          halfSpreadBps: 15,
          levelStepBps: 20,
          // Dealers re-quote as the company's worth changes, trade or not.
          anchor: 'FAIR',
          fairWeight: 0.05,
        ),
    ]),
  );
  final vf = addEntity(
    w,
    id: 'VALUE',
    kind: 'AGENT',
    name: 'Pension fund',
    economyId: eco,
    cash: 50000000 * scale * _k,
  );
  for (final tk in tickers) {
    giveUnits(w, vf, tk, 10000 * _k);
  }
  addAgent(
    w,
    valueAgent('VF:VALUE', vf, [
      for (final tk in tickers)
        target(tk, maxPosition: 20000 * _k, clip: 300 * _k, threshold: 0.1),
    ]),
  );
  final crowd = addEntity(
    w,
    id: 'CROWD',
    kind: 'AGENT',
    name: 'Retail traders',
    economyId: eco,
    cash: 10000000 * scale * _k,
  );
  addAgent(
    w,
    momentumAgent(
      'MOM:CROWD',
      crowd,
      tickers,
      hype: 0.3,
      clip: 100 * _k,
      maxPosition: 10000 * _k,
    ),
  );
  // Everyday flow (index funds, savers, sellers paying bills): ~0.3% of
  // the shares change hands a day, so even a quiet stock trades.
  final flow = addEntity(
    w,
    id: 'FLOW',
    kind: 'AGENT',
    name: 'Index funds and savers',
    economyId: eco,
    cash: 5000000 * scale * _k,
  );
  for (final tk in tickers) {
    giveUnits(w, flow, tk, 10000 * _k);
  }
  addAgent(
    w,
    noiseAgent(
      'NOISE:FLOW',
      flow,
      tickers,
      orderProbability: 0.6,
      clip: 500 * _k,
      maxDeviation: 5000 * _k,
    ),
  );
  // Options on the first operating company, written by a hedged dealer.
  final optioned = ops.first.equityId;
  w.vols[optioned] = VolState(
    underlyingId: optioned,
    baseVol: 0.3,
    volPerContract: 0.00001 / _k,
    maxVol: 2,
    halfSpreadVol: 0.02,
    realizedVol: 0.3,
  );
  final dealer = addEntity(
    w,
    id: 'DEALER',
    kind: 'AGENT',
    name: 'Options dealer',
    economyId: eco,
    cash: 50000000 * scale * _k,
    margin: const MarginPatch(
      initialRatio: 0.1,
      maintenanceRatio: 0.02,
      creditSpread: 0.01,
      borrowSpread: 0.05,
      lenderBankCompanyId: null,
    ),
  );
  addAgent(
    w,
    hedgerAgent('HEDGE:DEALER', dealer, [optioned], (5000 * _k).toInt()),
  );
  addAgent(
    w,
    bankAgent(
      'BANK:$bankTicker',
      bank.accountId,
      bank.id,
      fireSaleClip: 500 * _k,
    ),
  );
  addFreeFx(w, eco, c.major, c.baseRate, scale);
  schedule(
    w,
    1,
    NewsAction(headline: 'Markets open in ${c.name}'),
    'Free play: no crisis is scripted. Make your own.',
  );
  return w;
}
