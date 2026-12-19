/// Interest-rate swaps (fixed-for-floating), cross-currency swaps and FX
/// forwards. Party A is: the fixed PAYER (IRS), the payer of the foreign leg
/// (CCS — i.e. short the foreign currency), or the BUYER of foreign currency
/// (FX_FORWARD). Cash flows accrue every tick.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/pricing.dart';

String? swapDealerAccountId(WorldState w) {
  for (final c in w.companies.values) {
    if (c.kind == 'BANK' && c.status == 'ACTIVE') return c.accountId;
  }
  return null;
}

/// Covered-interest-parity forward: F = S · (1 + r_dom·T) / (1 + r_for·T).
double fxForwardRate(WorldState w, String fxInstrumentId, double years) {
  final inst = w.instruments[fxInstrumentId];
  if (inst is! FxSpotInstrument) {
    throw EngineError('NOT_FX', '$fxInstrumentId is not an FX instrument');
  }
  final s = markPrice(w, fxInstrumentId);
  final rd = numeraireEconomy(w).baseRate;
  final rf = riskFreeRate(w, inst.baseEconomyId);
  return (s * (1 + rd * years)) / (1 + rf * years);
}

SwapContract enterSwap(
  WorldState w, {
  required String kind,
  required String partyAAccountId,
  required double notional,
  required double years,
  String? partyBAccountId,
  String? economyId,
  String? fxInstrumentId,
  double? fixedRate,
}) {
  final b = partyBAccountId ?? swapDealerAccountId(w);
  if (b == null || b.isEmpty) {
    throw EngineError('NO_SWAP_DEALER', 'No swap dealer available');
  }
  if (b == partyAAccountId) {
    throw EngineError('SELF_SWAP', 'Cannot swap with yourself');
  }
  getAccount(w, partyAAccountId);
  final fxId = fxInstrumentId;
  var econId = economyId ?? numeraireEconomy(w).id;
  var strikeRate = 0.0;
  if (kind != 'IRS') {
    if (fxId == null || fxId.isEmpty) {
      throw EngineError('NEED_FX', 'CCS / FX_FORWARD require an FX instrument');
    }
    final fx = w.instruments[fxId];
    if (fx is! FxSpotInstrument) {
      throw EngineError('NOT_FX', 'Not an FX instrument');
    }
    econId = fx.baseEconomyId;
    strikeRate = kind == 'FX_FORWARD'
        ? fxForwardRate(w, fxId, years)
        : markPrice(w, fxId);
  }
  final swap = SwapContract(
    id: newId(w, 'SWP'),
    kind: kind,
    partyAAccountId: partyAAccountId,
    partyBAccountId: b,
    notional: notional,
    fixedRate:
        fixedRate ?? (kind == 'IRS' ? riskFreeRate(w, econId) + 0.001 : 0),
    economyId: econId,
    fxInstrumentId: fxId,
    strikeRate: strikeRate,
    startTick: w.tick,
    maturityTick: w.tick + jsRound(years * ticksPerYear).toInt(),
    status: 'ACTIVE',
    netPaidToA: 0,
  );
  w.swaps[swap.id] = swap;
  return swap;
}

/// Per-tick net cash flow to party A.
double _tickFlowToA(WorldState w, SwapContract s) {
  const dt = 1 / ticksPerYear;
  switch (s.kind) {
    case 'IRS':
      return s.notional * (riskFreeRate(w, s.economyId) - s.fixedRate) * dt;
    case 'CCS':
      // A receives numeraire-rate on notional, pays foreign rate on foreign
      // notional (valued at spot).
      final spot = markPrice(w, s.fxInstrumentId ?? '');
      final foreignUnits = s.notional / math.max(1e-9, s.strikeRate);
      final rd = numeraireEconomy(w).baseRate;
      final rf = riskFreeRate(w, s.economyId);
      return (s.notional * rd - foreignUnits * spot * rf) * dt;
    case 'FX_FORWARD':
      return 0;
  }
  throw StateError('unknown swap kind ${s.kind}');
}

/// Settlement at maturity paid to A.
double _finalFlowToA(WorldState w, SwapContract s) {
  final spot = markPrice(w, s.fxInstrumentId ?? '');
  final units = s.notional / math.max(1e-9, s.strikeRate);
  // A re-buys the foreign notional at spot
  if (s.kind == 'CCS') return s.notional - units * spot;
  if (s.kind == 'FX_FORWARD') return units * (spot - s.strikeRate);
  return 0;
}

void accrueSwaps(WorldState w) {
  for (final s in w.swaps.values) {
    if (s.status != 'ACTIVE') continue;
    final a = w.accounts[s.partyAAccountId];
    final b = w.accounts[s.partyBAccountId];
    if (a == null || b == null) continue;
    var flow = _tickFlowToA(w, s);
    if (w.tick >= s.maturityTick) {
      flow += _finalFlowToA(w, s);
      s.status = 'MATURED';
    }
    a.cash += flow;
    b.cash -= flow;
    s.netPaidToA += flow;
  }
}

/// Mark-to-market value to party A.
double swapMtm(WorldState w, SwapContract s) {
  if (s.status != 'ACTIVE') return 0;
  final years = math.max(0, s.maturityTick - w.tick) / ticksPerYear;
  switch (s.kind) {
    case 'IRS':
      final par = riskFreeRate(w, s.economyId);
      return s.notional * (par - s.fixedRate) * years;
    case 'CCS':
      final spot = markPrice(w, s.fxInstrumentId ?? '');
      final units = s.notional / math.max(1e-9, s.strikeRate);
      return s.notional - units * spot;
    case 'FX_FORWARD':
      final fwd = fxForwardRate(w, s.fxInstrumentId ?? '', years);
      final units = s.notional / math.max(1e-9, s.strikeRate);
      final df = 1 / (1 + numeraireEconomy(w).baseRate * years);
      return units * (fwd - s.strikeRate) * df;
  }
  throw StateError('unknown swap kind ${s.kind}');
}

double swapMtmForAccount(WorldState w, String accountId) {
  var v = 0.0;
  for (final s in w.swaps.values) {
    if (s.status != 'ACTIVE') continue;
    if (s.partyAAccountId == accountId) {
      v += swapMtm(w, s);
    } else if (s.partyBAccountId == accountId) {
      v -= swapMtm(w, s);
    }
  }
  return v;
}

/// DV01 of an IRS position to party A (value change per +1bp in floating
/// rate).
double swapDv01(WorldState w, SwapContract s) {
  if (s.kind != 'IRS') return 0;
  final years = math.max(0, s.maturityTick - w.tick) / ticksPerYear;
  return s.notional * 0.0001 * years;
}
