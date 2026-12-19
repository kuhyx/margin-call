/// Pre-trade risk checks: cash/inventory for cash accounts, buying power +
/// borrow for margin accounts.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/accounts/valuation.dart';
import 'package:margin_call/engine/core/types.dart';

const double _eps = 1e-9;

/// Pre-trade risk: cash accounts need cash/inventory; margin accounts need
/// buying power and an available borrow for shorts. Returns max allowed qty.
double maxAllowedQty(
  WorldState w,
  Account acct,
  Instrument inst,
  String side,
  double qty,
  double estPrice,
  String tag,
) {
  if (acct.unlimited || tag == 'LIQUIDATION' || tag == 'EXPIRY') return qty;
  if (acct.status == 'BANKRUPT') return 0;
  final held = acct.positions[inst.id]?.qty ?? 0.0;
  final unit = estPrice.abs() * inst.multiplier;
  if (side == 'SELL') {
    final closing = math.max<double>(0, math.min(qty, held));
    var openShort = qty - closing;
    if (openShort > _eps) {
      if (!acct.margin.enabled || !inst.shortable) {
        openShort = 0;
      } else {
        final supply = shortableSupply(w, inst);
        final room = math.max<double>(
          0,
          supply * inst.maxShortInterest - inst.shortInterest,
        );
        openShort = math.min(openShort, room);
        if (unit > 0) {
          openShort = math.min(
            openShort,
            math.max<double>(0, buyingPower(w, acct)) / unit,
          );
        }
      }
    }
    return closing + math.max<double>(0, openShort);
  }
  // BUY
  final covering = math.max<double>(0, math.min(qty, -held));
  var open = qty - covering;
  if (open > _eps && estPrice > 0) {
    final cap = acct.margin.enabled
        ? math.max<double>(0, buyingPower(w, acct))
        : math.max<double>(0, acct.cash);
    open = math.min(open, cap / unit);
  }
  return covering + math.max<double>(0, open);
}

double shortableSupply(WorldState w, Instrument inst) {
  switch (inst) {
    case EquityInstrument():
      return inst.floatShares;
    case FxSpotInstrument():
      final econ = w.economies[inst.baseEconomyId];
      return econ?.fx?.m0Supply ?? 0.0;
    case BondInstrument():
      return inst.unitsOutstanding;
    case MbsInstrument():
      return inst.unitsOutstanding;
    case EtfInstrument():
      return inst.unitsOutstanding;
    case PreferredInstrument():
      return inst.sharesOutstanding;
    case FutureInstrument():
      // futures shorts are new contracts, not borrows
      return double.infinity;
  }
}
