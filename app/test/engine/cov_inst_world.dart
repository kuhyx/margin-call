// Shared world builder for the cov_inst_* coverage tests.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

EconomyFxOpts fxOpts({
  String regime = 'PEGGED',
  double peg = 1.1,
  double reserves = 1000000,
}) => EconomyFxOpts(
  regime: regime,
  pegRate: peg,
  floorPrice: peg * 0.98,
  ceilingPrice: peg * 1.02,
  reserves: reserves,
  m0Supply: 500000,
  defenseTriggerReserveFraction: 0.5,
  defenseRate: 0.2,
  painThresholdOutputGap: -0.05,
  maxDefenseTicks: 480,
  defenseClipNotional: 10000,
  symbol: 'EURUSD',
  pppFairValue: 1.2,
);

typedef InstWorld = ({WorldState w, String a, String b, String bank});

/// US (numeraire, 4%) + EU (2%, FX regime [regime]) economies, a bank
/// company, ACME equity and two cash-rich agent accounts A and B.
InstWorld instWorld({String regime = 'PEGGED'}) {
  final w = emptyWorld(
    scenarioId: 't',
    scenarioName: 't',
    startYear: 2000,
    seed: 7,
    durationTicks: 1000,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(
      id: 'US',
      name: 'US',
      currency: 'USD',
      isNumeraire: true,
      baseRate: 0.04,
    ),
  );
  addEconomy(
    w,
    EconomyOpts(
      id: 'EU',
      name: 'EU',
      currency: 'EUR',
      baseRate: 0.02,
      fx: fxOpts(regime: regime),
    ),
  );
  final bank = addCompany(
    w,
    CompanyOpts(
      id: 'BANK',
      name: 'Bank',
      ticker: 'BNK',
      kind: 'BANK',
      economyId: 'US',
      shares: 1000000,
      price: 50,
      cash: 100000000,
      bank: CompanyBankOpts(deposits: 80000000),
    ),
  );
  addCompany(
    w,
    CompanyOpts(
      id: 'ACME',
      name: 'Acme',
      ticker: 'ACME',
      economyId: 'US',
      shares: 1000000,
      price: 10,
      cash: 1000000,
      operatingAssets: 5000000,
      revenue: 8000000,
    ),
  );
  String mk(String id) => addEntity(
    w,
    id: id,
    kind: 'AGENT',
    name: id,
    economyId: 'US',
    cash: 1000000,
  );
  return (w: w, a: mk('A'), b: mk('B'), bank: bank.accountId);
}

/// Matches a thrown EngineError with the given code.
Matcher throwsCode(String c) =>
    throwsA(isA<EngineError>().having((e) => e.code, 'code', c));

/// Adds an ETF holding 10 ACME shares per unit (creation unit 5, 10bp fee)
/// sponsored by a new entity; returns the sponsor account id.
String addEtf(WorldState w) {
  final sponsor = addEntity(
    w,
    id: 'SPON',
    kind: 'AGENT',
    name: 'Sponsor',
    economyId: 'US',
    cash: 0,
  );
  addInstrument(
    w,
    EtfInstrument(
      id: 'ETF:X',
      symbol: 'XETF',
      name: 'X ETF',
      economyId: 'US',
      tickSize: 0.01,
      multiplier: 1,
      listed: true,
      shortable: true,
      borrowSpread: 0.01,
      maxShortInterest: 1000000,
      shortInterest: 0,
      referencePrice: 100,
      halted: false,
      delisted: false,
      basket: [BasketLeg(instrumentId: 'EQ:ACME', qtyPerUnit: 10)],
      unitsOutstanding: 0,
      sponsorAccountId: sponsor,
      creationUnit: 5,
      creationFeeBps: 10,
    ),
  );
  return sponsor;
}

/// A bond issued by [issuerAccountId] (face 100, 5% coupon, 5y).
BondInstrument addBond(
  WorldState w,
  String id,
  String issuerAccountId, {
  String? issuerCompanyId,
}) {
  final b = BondInstrument(
    id: id,
    symbol: id,
    name: id,
    economyId: 'US',
    tickSize: 0.01,
    multiplier: 1,
    listed: true,
    shortable: true,
    borrowSpread: 0.01,
    maxShortInterest: 1000000,
    shortInterest: 0,
    referencePrice: 100,
    halted: false,
    delisted: false,
    issuerCompanyId: issuerCompanyId,
    issuerAccountId: issuerAccountId,
    face: 100,
    couponRate: 0.05,
    issueTick: 0,
    maturityTick: 5 * ticksPerYear,
    unitsOutstanding: 1000,
    seniority: 'SENIOR',
    covenants: Covenants(),
    rating: 'A',
    defaulted: false,
  );
  addInstrument(w, b);
  return b;
}
