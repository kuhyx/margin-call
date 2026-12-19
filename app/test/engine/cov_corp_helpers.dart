// Shared world builders for the cov_corp_* tests.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

WorldState corpWorld() {
  final w = emptyWorld(
    scenarioId: 'corp',
    scenarioName: 'corp',
    startYear: 1985,
    seed: 5,
    durationTicks: 480,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(id: 'US', name: 'US', currency: 'USD', isNumeraire: true),
  );
  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'Raider',
    economyId: 'US',
    cash: 10000000,
  );
  return w;
}

Company corpCompany(
  WorldState w,
  String id, {
  String? kind,
  String? jurisdiction,
  double shares = 1000000,
  double price = 20,
  double cash = 2000000,
  double assets = 25000000,
  double revenue = 30000000,
  double? publicFloat,
  CompanyBankOpts? bank,
  String? rating,
  double? dps,
}) => addCompany(
  w,
  CompanyOpts(
    id: id,
    name: 'Co $id',
    ticker: id,
    kind: kind,
    jurisdiction: jurisdiction,
    economyId: 'US',
    shares: shares,
    price: price,
    cash: cash,
    operatingAssets: assets,
    revenue: revenue,
    ebitdaMargin: 0.2,
    publicFloat: publicFloat,
    bank: bank,
    rating: rating,
    dividendPerShare: dps,
  ),
);

String playerAcct(WorldState w) => w.entities[w.playerEntityId]!.accountId;

/// Gives the player [fraction] of the company's shares (taken from float).
void giveStake(WorldState w, Company c, double fraction) {
  final qty = c.sharesOutstanding * fraction;
  final pub = w.accounts[c.publicFloatAccountId]!;
  pub.positions[c.equityId]!.qty -= qty;
  w.accounts[playerAcct(w)]!.positions[c.equityId] = Position(
    qty: qty,
    avgCost: 20,
    realizedPnl: 0,
  );
}

Loan corpLoan(
  WorldState w,
  Company borrower,
  double principal, {
  String? lender,
  double fixedRate = 0.1,
  String rateType = 'FIXED',
  double spread = 0.02,
}) {
  final l = Loan(
    id: 'L${w.loans.length}',
    kind: 'COMMERCIAL',
    lenderAccountId: lender ?? w.systemAccountId,
    borrowerAccountId: borrower.accountId,
    principal: principal,
    rateType: rateType,
    fixedRate: fixedRate,
    spread: spread,
    economyId: 'US',
    originationTick: 0,
    maturityTick: 1000,
    seniority: 'SENIOR',
    covenants: Covenants(),
    status: 'ACTIVE',
    interestPaid: 0,
  );
  w.loans[l.id] = l;
  return l;
}

/// Moves [fraction] of [c]'s shares from the public float to [accountId].
void giveFloatTo(WorldState w, Company c, String accountId, double fraction) {
  final qty = c.sharesOutstanding * fraction;
  w.accounts[c.publicFloatAccountId]!.positions[c.equityId]!.qty -= qty;
  final p = w.accounts[accountId]!.positions[c.equityId];
  if (p == null) {
    w.accounts[accountId]!.positions[c.equityId] = Position(
      qty: qty,
      avgCost: 20,
      realizedPnl: 0,
    );
  } else {
    p.qty += qty;
  }
}

void expectCode(void Function() f, String code) =>
    expect(f, throwsA(isA<EngineError>().having((e) => e.code, 'code', code)));
