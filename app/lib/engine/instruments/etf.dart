/// ETF creation / redemption. Authorized participants deliver the basket to
/// the sponsor in exchange for new units (creation) or the reverse
/// (redemption). With `buyBasket` the AP sources/sells the basket on the LOB
/// at market.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/pricing.dart';

EtfInstrument _getEtf(WorldState w, String etfId) {
  final etf = w.instruments[etfId];
  if (etf is! EtfInstrument) {
    throw EngineError('NOT_ETF', '$etfId is not an ETF');
  }
  return etf;
}

double createEtfUnits(
  WorldState w,
  String apAccountId,
  String etfId,
  double units,
  bool buyBasket,
) {
  final etf = _getEtf(w, etfId);
  final ap = getAccount(w, apAccountId);
  var n = (units / etf.creationUnit).floorToDouble() * etf.creationUnit;
  if (n <= 0) return 0;
  if (buyBasket) {
    for (final leg in etf.basket) {
      final need =
          leg.qtyPerUnit * n -
          math.max(0, ap.positions[leg.instrumentId]?.qty ?? 0.0);
      if (need > 0) {
        submitOrder(
          w,
          MarketOrderRequest(
            accountId: ap.id,
            instrumentId: leg.instrumentId,
            side: 'BUY',
            qty: need,
            tag: 'AGENT',
          ),
        );
      }
    }
  }
  for (final leg in etf.basket) {
    n = math.min(
      n,
      (math.max(0, ap.positions[leg.instrumentId]?.qty ?? 0.0) / leg.qtyPerUnit)
          .floorToDouble(),
    );
  }
  n = (n / etf.creationUnit).floorToDouble() * etf.creationUnit;
  if (n <= 0) return 0;
  final sponsor = getAccount(w, etf.sponsorAccountId);
  for (final leg in etf.basket) {
    final q = leg.qtyPerUnit * n;
    final apP = ap.positions[leg.instrumentId]!..qty -= q;
    (sponsor.positions[leg.instrumentId] ??= Position(
      qty: 0,
      avgCost: apP.avgCost,
      realizedPnl: 0,
    )).qty += q;
  }
  final nav = etfNav(w, etf);
  final fee = (nav * n * etf.creationFeeBps) / 10000;
  ap.cash -= fee;
  sponsor.cash += fee;
  final p = ap.positions[etf.id] ??= Position(
    qty: 0,
    avgCost: nav,
    realizedPnl: 0,
  );
  p
    ..avgCost =
        (p.avgCost * math.max(0, p.qty) + nav * n) /
        math.max(1, math.max(0, p.qty) + n)
    ..qty += n;
  etf.unitsOutstanding += n;
  nextSeq(w);
  emit(
    w,
    'ETF_CREATION',
    '${jsStr(n)} ${etf.symbol} units created at NAV ${jsFixed(nav, 2)}',
    {'etfId': etfId, 'units': n, 'nav': nav},
  );
  return n;
}

double redeemEtfUnits(
  WorldState w,
  String apAccountId,
  String etfId,
  double units,
  bool sellBasket,
) {
  final etf = _getEtf(w, etfId);
  final ap = getAccount(w, apAccountId);
  final sponsor = getAccount(w, etf.sponsorAccountId);
  final held = math.max(0, ap.positions[etf.id]?.qty ?? 0.0);
  final n =
      (math.min(units, held) / etf.creationUnit).floorToDouble() *
      etf.creationUnit;
  if (n <= 0) return 0;
  ap.positions[etf.id]!.qty -= n;
  etf.unitsOutstanding -= n;
  for (final leg in etf.basket) {
    final q = leg.qtyPerUnit * n;
    final sp = sponsor.positions[leg.instrumentId];
    if (sp != null) sp.qty -= q;
    (ap.positions[leg.instrumentId] ??= Position(
      qty: 0,
      avgCost: 0,
      realizedPnl: 0,
    )).qty += q;
    if (sellBasket) {
      submitOrder(
        w,
        MarketOrderRequest(
          accountId: ap.id,
          instrumentId: leg.instrumentId,
          side: 'SELL',
          qty: q,
          tag: 'AGENT',
        ),
      );
    }
  }
  emit(w, 'ETF_REDEMPTION', '${jsStr(n)} ${etf.symbol} units redeemed', {
    'etfId': etfId,
    'units': n,
  });
  return n;
}
