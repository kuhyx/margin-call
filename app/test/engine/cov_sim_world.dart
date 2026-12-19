// Shared world for the cov_sim_* command tests (not a test file itself).
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/sim/commands.dart';

const player = 'ACC:PLAYER';
const other = 'ACC:OTHER';
const mm = 'ACC:MM';

/// US (numeraire) + UK (pegged GBP), BANK, ACME, TGT, a PLAYER, an OTHER
/// trader, a market maker quoting ACME, a property market, an ETF on ACME
/// and an OIL commodity.
WorldState cmdWorld() {
  final w = emptyWorld(
    scenarioId: 'cmd',
    scenarioName: 'cmd',
    startYear: 2000,
    seed: 4,
    durationTicks: 1000,
    numeraire: 'USD',
  );
  addEconomy(
    w,
    EconomyOpts(id: 'US', name: 'US', currency: 'USD', isNumeraire: true),
  );
  addEconomy(
    w,
    EconomyOpts(
      id: 'UK',
      name: 'UK',
      currency: 'GBP',
      fx: EconomyFxOpts(
        regime: 'FLOAT',
        pegRate: 1.5,
        floorPrice: 1.2,
        ceilingPrice: 1.8,
        reserves: 1e8,
        m0Supply: 1e8,
        defenseTriggerReserveFraction: 0.5,
        defenseRate: 0.1,
        painThresholdOutputGap: -0.05,
        maxDefenseTicks: 10,
        defenseClipNotional: 1e5,
        symbol: 'GBPUSD',
        pppFairValue: 1.5,
      ),
    ),
  );
  addCompany(
    w,
    CompanyOpts(
      id: 'BANK',
      name: 'First Bank',
      ticker: 'FB',
      kind: 'BANK',
      economyId: 'US',
      shares: 1000000,
      price: 50,
      cash: 500000000,
      bank: CompanyBankOpts(deposits: 400000000),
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
      cash: 5000000,
      operatingAssets: 20000000,
      revenue: 30000000,
    ),
  );
  addCompany(
    w,
    CompanyOpts(
      id: 'TGT',
      name: 'Target',
      ticker: 'TGT',
      economyId: 'US',
      shares: 1000000,
      price: 20,
      cash: 2000000,
      operatingAssets: 25000000,
      revenue: 30000000,
    ),
  );
  addEntity(
    w,
    id: 'PLAYER',
    kind: 'PLAYER',
    name: 'Me',
    economyId: 'US',
    cash: 10000000,
  );
  addEntity(
    w,
    id: 'OTHER',
    kind: 'AGENT',
    name: 'Other',
    economyId: 'US',
    cash: 1000000,
  );
  addEntity(
    w,
    id: 'MM',
    kind: 'AGENT',
    name: 'MM',
    economyId: 'US',
    cash: 100000000,
  );
  giveUnits(w, mm, 'EQ:ACME', 5000);
  giveUnits(w, mm, 'EQ:TGT', 5000);
  submitOrder(
    w,
    LimitOrderRequest(
      accountId: mm,
      instrumentId: 'EQ:ACME',
      side: 'SELL',
      qty: 5000,
      price: 10.5,
    ),
  );
  submitOrder(
    w,
    LimitOrderRequest(
      accountId: mm,
      instrumentId: 'EQ:ACME',
      side: 'BUY',
      qty: 5000,
      price: 9.5,
    ),
  );
  w.propertyMarkets['US'] = PropertyMarket(
    economyId: 'US',
    priceIndex: 100,
    initialPriceIndex: 100,
    rentalYield: 0.035,
    momentum: 0.05,
    foreclosureOverhang: 0,
    transactionCost: 0.06,
  );
  w.commodities['OIL'] = CommodityState(
    id: 'OIL',
    name: 'Oil',
    unit: 'bbl',
    maxStorageCapacity: 1000,
    industryInventory: 0,
    productionPerTick: 10,
    consumptionPerTick: 10,
    storageC0: 0.0005,
    storageK: 0.00002,
    deliveryPenalty: 60,
    longRunPrice: 45,
    lastStorageCost: 0,
  );
  final sponsor = addEntity(
    w,
    id: 'SPONSOR',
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
      maxShortInterest: 1e9,
      shortInterest: 0,
      referencePrice: 10,
      halted: false,
      delisted: false,
      basket: [BasketLeg(instrumentId: 'EQ:ACME', qtyPerUnit: 1)],
      unitsOutstanding: 0,
      sponsorAccountId: sponsor,
      creationUnit: 100,
      creationFeeBps: 5,
    ),
  );
  return w;
}

Object? ok(CommandResult r) {
  expect(r, isA<CommandOk>(), reason: r is CommandErr ? r.error : null);
  expect(r.ok, isTrue);
  return (r as CommandOk).value;
}

CommandErr err(CommandResult r, String code) {
  expect(r, isA<CommandErr>());
  expect(r.ok, isFalse);
  final e = r as CommandErr;
  expect(e.code, code, reason: e.error);
  return e;
}
