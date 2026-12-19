import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/accounts/valuation.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/instruments/swaps.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const und = 'EQ:ACME';

Loan loan(String id, String lender, String borrower, String status) => Loan(
  id: id,
  kind: 'COMMERCIAL',
  lenderAccountId: lender,
  borrowerAccountId: borrower,
  principal: 1000,
  rateType: 'FIXED',
  fixedRate: 0.05,
  spread: 0,
  economyId: 'US',
  originationTick: 0,
  maturityTick: 100,
  seniority: 'SENIOR',
  covenants: Covenants(),
  status: status,
  interestPaid: 0,
);

void main() {
  test('long, short, zero and unknown positions; unlisted at reference', () {
    final r = instWorld();
    final w = r.w;
    final priv0 = addCompany(
      w,
      CompanyOpts(
        id: 'PRIV',
        name: 'Private',
        ticker: 'PRV',
        economyId: 'US',
        shares: 1000,
        price: 7,
        cash: 1000,
        listed: false,
      ),
    );
    expect(priv0.equityId, 'EQ:PRV');
    final a = w.accounts[r.a]!;
    giveUnits(w, r.a, und, 100, 10); // long 100 @ 10
    giveUnits(w, r.a, 'EQ:PRV', 20, 7);
    a.positions['EQ:NONE'] = Position(qty: 5, avgCost: 1, realizedPnl: 0);
    a.positions['EQ:BNK'] = Position(qty: 0, avgCost: 1, realizedPnl: 0);
    final priv = w.instruments['EQ:PRV']! as EquityInstrument;
    expect(priv.listed, isFalse);
    final bs = balanceSheet(w, a);
    expect(bs.longValue, closeTo(100 * 10 + 20 * priv.referencePrice, 1e-9));
    expect(bs.shortLiability, 0);
    expect(bs.cash, 1000000);
    expect(bs.totalAssets, closeTo(1000000 + bs.longValue, 1e-9));
    expect(bs.totalDebt, 0);
    expect(bs.equity, bs.totalAssets);
    expect(bs.marginRatio, 1);
    expect(bs.grossExposure, bs.longValue);
    expect(accountEquity(w, a), bs.equity);
    // Short ACME: liability at the mark, cash alone counts as an asset.
    final b = w.accounts[r.b]!;
    b.positions[und] = Position(qty: -50, avgCost: 10, realizedPnl: 0);
    final sb = balanceSheet(w, b);
    expect(sb.shortLiability, 500);
    expect(sb.totalDebt, 500);
    expect(sb.equity, 1000000 - 500);
    expect(sb.marginRatio, closeTo(999500 / 1000000, 1e-12));
    expect(sb.grossExposure, 500);
  });

  test('options: assets, liabilities, zero qty, missing and expired', () {
    final r = instWorld();
    final w = r.w;
    w.vols[und] = VolState(
      underlyingId: und,
      baseVol: 0.3,
      volPerContract: 0.001,
      maxVol: 0.5,
      halfSpreadVol: 0.02,
      realizedVol: 0.2,
    );
    final s = listOptionSeries(w, und, [10, 12], [ticksPerYear], ['CALL']);
    final s10 = s[0];
    final s12 = s[1];
    final a = w.accounts[r.a]!;
    a.options[s10.id] = OptionPosition(seriesId: s10.id, qty: 3, avgPremium: 1);
    a.options[s12.id] = OptionPosition(
      seriesId: s12.id,
      qty: -2,
      avgPremium: 1,
    );
    a.options['OPT:GONE'] = OptionPosition(
      seriesId: 'OPT:GONE',
      qty: 4,
      avgPremium: 1,
    );
    a.options['Z'] = OptionPosition(seriesId: s10.id, qty: 0, avgPremium: 1);
    final p10 = blackScholes(optionInputs(w, s10)).price;
    final p12 = blackScholes(optionInputs(w, s12)).price;
    final bs = balanceSheet(w, a);
    expect(bs.optionAssets, closeTo(3 * p10 * s10.multiplier, 1e-9));
    expect(bs.optionLiabilities, closeTo(2 * p12 * s12.multiplier, 1e-9));
    expect(
      bs.grossExposure,
      closeTo(bs.optionAssets + bs.optionLiabilities, 1e-9),
    );
    expect(bs.totalDebt, closeTo(bs.optionLiabilities, 1e-9));
    s10.expired = true;
    s12.expired = true;
    final ex = balanceSheet(w, a);
    expect(ex.optionAssets, 0);
    expect(ex.optionLiabilities, 0);
  });

  test('property, inventory, loans and OTC mark-to-market', () {
    final r = instWorld();
    final w = r.w;
    w.propertyMarkets['US'] = PropertyMarket(
      economyId: 'US',
      priceIndex: 120,
      initialPriceIndex: 100,
      rentalYield: 0.05,
      momentum: 0,
      foreclosureOverhang: 0,
      transactionCost: 0.02,
    );
    w.commodities['OIL'] = CommodityState(
      id: 'OIL',
      name: 'Oil',
      unit: 'bbl',
      maxStorageCapacity: 1000,
      industryInventory: 500,
      productionPerTick: 10,
      consumptionPerTick: 4,
      storageC0: 0.01,
      storageK: 0.001,
      deliveryPenalty: 5,
      longRunPrice: 50,
      lastStorageCost: 0,
    );
    final a = w.accounts[r.a]!;
    a.properties['US'] = 3;
    a.properties['XX'] = 9; // no market -> worth nothing
    a.storage['OIL'] = StorageLease(
      commodityId: 'OIL',
      capacity: 100,
      inventory: 20,
    );
    expect(physicalMark(w, 'OIL'), 50);
    w.loans['L1'] = loan('L1', r.a, r.b, 'ACTIVE'); // a lends
    w.loans['L2'] = loan('L2', r.b, r.a, 'ACTIVE'); // a borrows
    w.loans['L3'] = loan('L3', r.b, r.a, 'REPAID'); // ignored
    final bs = balanceSheet(w, a);
    expect(bs.propertyValue, 360);
    expect(bs.inventoryValue, 1000);
    expect(bs.loansReceivable, 1000);
    expect(bs.loansPayable, 1000);
    expect(bs.totalAssets, closeTo(1000000 + 360 + 1000 + 1000, 1e-9));
    expect(bs.totalDebt, 1000);
    // Swap: a pays fixed above the floating rate -> MTM sign decides side.
    enterSwap(
      w,
      kind: 'IRS',
      partyAAccountId: r.a,
      partyBAccountId: r.b,
      notional: 1000000,
      years: 5,
      fixedRate: 0.10,
    );
    final mtm = swapMtmForAccount(w, r.a);
    expect(mtm, isNot(0));
    final sa = balanceSheet(w, a);
    final sb = balanceSheet(w, w.accounts[r.b]!);
    expect(sa.otcAssets, mtm > 0 ? mtm : 0);
    expect(sa.otcLiabilities, mtm < 0 ? -mtm : 0);
    expect(sb.otcAssets, mtm < 0 ? -mtm : 0);
    expect(sb.otcLiabilities, mtm > 0 ? mtm : 0);
  });

  test('margin ratio edge cases, buying power and leverage', () {
    final r = instWorld();
    final w = r.w;
    // Empty account: no assets, no debt.
    final a = w.accounts[r.a]!..cash = 0;
    expect(balanceSheet(w, a).marginRatio, 1);
    expect(buyingPower(w, a), 0); // cash-only account, cash = 0
    expect(leverage(w, a), double.infinity);
    // Pure debt: no assets, negative equity.
    a.cash = -500;
    final neg = balanceSheet(w, a);
    expect(neg.totalAssets, 0);
    expect(neg.totalDebt, 500);
    expect(neg.marginRatio, -1);
    a.margin
      ..enabled = true
      ..initialRatio = 0.5;
    expect(buyingPower(w, a), 0);
    // Healthy margin account: E / initial - A.
    a.cash = 1000;
    giveUnits(w, r.a, und, 100, 10); // 1000 of stock, cash stays 1000
    final bs = balanceSheet(w, a);
    expect(bs.totalAssets, closeTo(a.cash + 1000, 1e-9));
    expect(buyingPower(w, a), closeTo(bs.equity / 0.5 - bs.totalAssets, 1e-9));
    expect(leverage(w, a), closeTo(bs.totalAssets / bs.equity, 1e-12));
    a.margin.initialRatio = 0; // divisor floored at 0.01
    expect(buyingPower(w, a), closeTo(bs.equity / 0.01 - bs.totalAssets, 1e-6));
    // Cash account: buying power is just non-negative cash.
    a.margin.enabled = false;
    expect(buyingPower(w, a), a.cash);
    a.cash = -5;
    expect(buyingPower(w, a), 0);
  });

  test('accountsOfOwner filters by ownerId', () {
    final r = instWorld();
    final w = r.w;
    final a = w.accounts[r.a]!;
    final b = w.accounts[r.b]!;
    expect(accountsOfOwner(w, a.ownerId).map((x) => x.id), contains(r.a));
    expect(accountsOfOwner(w, a.ownerId).contains(b), a.ownerId == b.ownerId);
    expect(accountsOfOwner(w, 'nobody'), isEmpty);
  });
}
