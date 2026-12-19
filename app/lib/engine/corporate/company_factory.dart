/// Low-level company factory used by scenarios and INCORPORATE.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/market/orderbook.dart';

class CompanyRecordOpts {
  CompanyRecordOpts({
    required this.id,
    required this.name,
    required this.ticker,
    required this.kind,
    required this.jurisdiction,
    required this.economyId,
    required this.shares,
    required this.cash,
    required this.listed,
    this.createdByPlayer,
    this.floatShares,
    this.referencePrice,
    this.maxShortInterest,
    this.borrowSpread,
    this.tickSize,
  });

  String id;
  String name;
  String ticker;
  String kind;
  String jurisdiction;
  String economyId;
  double shares;
  double cash;
  bool listed;
  bool? createdByPlayer;
  double? floatShares;
  double? referencePrice;
  double? maxShortInterest;
  double? borrowSpread;
  double? tickSize;
}

/// Low-level: create company + entity + account + equity instrument (+ book
/// if listed).
Company createCompanyRecord(WorldState w, CompanyRecordOpts o) {
  final entityId = 'ENT:${o.id}';
  final accountId = 'ACC:${o.id}';
  final equityId = 'EQ:${o.ticker}';
  if (w.instruments[equityId] != null) {
    throw EngineError('DUP_TICKER', 'Ticker ${o.ticker} exists');
  }
  w.entities[entityId] = Entity(
    id: entityId,
    kind: 'COMPANY',
    name: o.name,
    accountId: accountId,
    jurisdiction: o.jurisdiction,
    companyId: o.id,
  );
  createAccount(
    w,
    id: accountId,
    ownerId: entityId,
    name: o.name,
    economyId: o.economyId,
    cash: o.cash,
  );
  final eq = EquityInstrument(
    id: equityId,
    symbol: o.ticker,
    name: o.name,
    economyId: o.economyId,
    tickSize: o.tickSize ?? 0.01,
    multiplier: 1,
    listed: o.listed,
    shortable: o.listed,
    borrowSpread: o.borrowSpread ?? 0.005,
    maxShortInterest: o.maxShortInterest ?? 0.5,
    shortInterest: 0,
    referencePrice: o.referencePrice ?? 1,
    halted: false,
    delisted: false,
    companyId: o.id,
    sharesOutstanding: o.shares,
    floatShares: o.floatShares ?? o.shares,
  );
  w.instruments[equityId] = eq;
  if (o.listed) w.books[equityId] = createBook(equityId);
  final c = Company(
    id: o.id,
    name: o.name,
    ticker: o.ticker,
    kind: o.kind,
    jurisdiction: o.jurisdiction,
    economyId: o.economyId,
    accountId: accountId,
    equityId: equityId,
    sharesOutstanding: o.shares,
    operatingAssets: 0,
    revenueRunRate: 0,
    ebitdaMargin: 0,
    revenueGrowth: 0,
    gdpBeta: 0,
    depreciationRate: 0,
    dividendPerShare: 0,
    taxLossCarryforward: 0,
    retainedEarnings: 0,
    accruals: emptyAccruals(),
    statements: [],
    rating: 'BBB',
    ratingHistory: [],
    status: 'ACTIVE',
    tenderPremiumRange: [0.15, 0.6],
    covenantBreaches: 0,
    createdByPlayer: o.createdByPlayer ?? false,
  );
  w.companies[c.id] = c;
  return c;
}
