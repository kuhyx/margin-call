/// Account balance sheet & margin math.
///
///   Margin_Ratio = (Total_Assets − Total_Debt) / Total_Assets
///
/// Total_Debt includes the negative-cash margin loan, the market value of
/// every borrowed (short) unit, written options, loans payable and negative
/// OTC MTM.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/instruments/swaps.dart';
import 'package:margin_call/engine/market/pricing.dart';

class BalanceSheet {
  BalanceSheet({
    required this.cash,
    required this.longValue,
    required this.shortLiability,
    required this.optionAssets,
    required this.optionLiabilities,
    required this.propertyValue,
    required this.inventoryValue,
    required this.loansReceivable,
    required this.loansPayable,
    required this.otcAssets,
    required this.otcLiabilities,
    required this.totalAssets,
    required this.totalDebt,
    required this.equity,
    required this.marginRatio,
    required this.grossExposure,
  });

  double cash;
  double longValue;
  double shortLiability;
  double optionAssets;
  double optionLiabilities;
  double propertyValue;
  double inventoryValue;
  double loansReceivable;
  double loansPayable;
  double otcAssets;
  double otcLiabilities;
  double totalAssets;
  double totalDebt;
  double equity;
  double marginRatio;
  double grossExposure;
}

BalanceSheet balanceSheet(WorldState w, Account acct) {
  var longValue = 0.0;
  var shortLiability = 0.0;
  for (final e in acct.positions.entries) {
    final iid = e.key;
    final p = e.value;
    if (p.qty == 0) continue;
    final inst = w.instruments[iid];
    if (inst == null) continue;
    final px = inst is EquityInstrument && !inst.listed
        ? inst.referencePrice
        : markPrice(w, iid);
    final v = p.qty * px * inst.multiplier;
    if (v >= 0) {
      longValue += v;
    } else {
      shortLiability += -v;
    }
  }
  var optionAssets = 0.0;
  var optionLiabilities = 0.0;
  for (final op in acct.options.values) {
    if (op.qty == 0) continue;
    final series = w.options[op.seriesId];
    if (series == null || series.expired) continue;
    final g = blackScholes(optionInputs(w, series));
    final v = op.qty * g.price * series.multiplier;
    if (v >= 0) {
      optionAssets += v;
    } else {
      optionLiabilities += -v;
    }
  }
  var propertyValue = 0.0;
  for (final e in acct.properties.entries) {
    propertyValue += e.value * (w.propertyMarkets[e.key]?.priceIndex ?? 0);
  }
  var inventoryValue = 0.0;
  for (final lease in acct.storage.values) {
    inventoryValue += lease.inventory * physicalMark(w, lease.commodityId);
  }
  var loansReceivable = 0.0;
  var loansPayable = 0.0;
  for (final loan in w.loans.values) {
    if (loan.status != 'ACTIVE') continue;
    if (loan.lenderAccountId == acct.id) loansReceivable += loan.principal;
    if (loan.borrowerAccountId == acct.id) loansPayable += loan.principal;
  }
  final otc = cdsMtmForAccount(w, acct.id) + swapMtmForAccount(w, acct.id);
  final otcAssets = math.max<double>(0, otc);
  final otcLiabilities = math.max<double>(0, -otc);
  final cash = acct.cash;
  final totalAssets =
      math.max<double>(0, cash) +
      longValue +
      optionAssets +
      propertyValue +
      inventoryValue +
      loansReceivable +
      otcAssets;
  final totalDebt =
      math.max<double>(0, -cash) +
      shortLiability +
      optionLiabilities +
      loansPayable +
      otcLiabilities;
  final equity = totalAssets - totalDebt;
  return BalanceSheet(
    cash: cash,
    longValue: longValue,
    shortLiability: shortLiability,
    optionAssets: optionAssets,
    optionLiabilities: optionLiabilities,
    propertyValue: propertyValue,
    inventoryValue: inventoryValue,
    loansReceivable: loansReceivable,
    loansPayable: loansPayable,
    otcAssets: otcAssets,
    otcLiabilities: otcLiabilities,
    totalAssets: totalAssets,
    totalDebt: totalDebt,
    equity: equity,
    marginRatio: totalAssets > 0
        ? equity / totalAssets
        : (equity >= 0 ? 1.0 : -1.0),
    grossExposure:
        longValue + shortLiability + optionAssets + optionLiabilities,
  );
}

double accountEquity(WorldState w, Account acct) =>
    balanceSheet(w, acct).equity;

/// Additional gross exposure X that keeps (E)/(A+X) >= initialRatio:
///   X <= E / initialRatio − A
double buyingPower(WorldState w, Account acct) {
  final bs = balanceSheet(w, acct);
  if (!acct.margin.enabled) return math.max(0, acct.cash);
  if (bs.equity <= 0) return 0;
  return math.max(
    0,
    bs.equity / math.max(0.01, acct.margin.initialRatio) - bs.totalAssets,
  );
}

double leverage(WorldState w, Account acct) {
  final bs = balanceSheet(w, acct);
  return bs.equity > 0 ? bs.totalAssets / bs.equity : double.infinity;
}

List<Account> accountsOfOwner(WorldState w, String ownerId) =>
    w.accounts.values.where((a) => a.ownerId == ownerId).toList();
