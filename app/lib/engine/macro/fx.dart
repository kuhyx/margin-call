/// Currency regimes.
///
/// FREE_FLOATING — price set purely by the FX order book.
/// PEGGED        — CB rests standing bids at Floor_Price funded by finite
///                 Foreign_Reserves; when reserves hit zero the peg snaps
///                 to FREE_FLOATING automatically.
/// CURRENCY_BOARD— 100% backing: Foreign_Reserves == M0 × Peg_Rate. Every unit
///                 sold to the board retires one unit of M0, so reserves can
///                 never run out before the local money supply does.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';

const double _eps = 1e-6;

List<Economy> fxEconomies(WorldState w) {
  return w.economies.values.where((e) => e.fx != null).toList();
}

/// Reserves mirror the CB account's numeraire cash.
void syncReserves(WorldState w, Economy econ) {
  final fx = econ.fx;
  if (fx == null) return;
  fx.reserves = getAccount(w, econ.centralBankAccountId).cash;
}

/// Called each tick by the CentralBankDesk agent: refresh standing defense
/// orders.
void runFxDesk(WorldState w, Economy econ) {
  final fx = econ.fx;
  if (fx == null) return;
  final book = w.books[fx.instrumentId];
  if (book == null) return;
  syncReserves(w, econ);
  final cbId = econ.centralBankAccountId;
  if (fx.regime == 'FREE_FLOATING') {
    cancelAllForAccount(book, cbId);
    return;
  }
  if (fx.regime == 'PEGGED' && fx.reserves <= _eps + fx.floorPrice) {
    snapPeg(w, econ);
    return;
  }
  cancelAllForAccount(book, cbId, 'PEG_DEFENSE');
  cancelAllForAccount(book, cbId, 'CURRENCY_BOARD');
  final tag = fx.regime == 'CURRENCY_BOARD' ? 'CURRENCY_BOARD' : 'PEG_DEFENSE';
  // Bid: the CB buys its own currency with reserves. Board bids its full
  // reserves.
  final bidPx = fx.regime == 'CURRENCY_BOARD' ? fx.pegRate : fx.floorPrice;
  final reserveUnits = math.max(0, fx.reserves) / bidPx;
  final clipUnits = fx.regime == 'CURRENCY_BOARD'
      ? reserveUnits
      : math.min(reserveUnits, fx.defenseClipNotional / bidPx);
  if (clipUnits > _eps) {
    submitOrder(
      w,
      IcebergOrderRequest(
        accountId: cbId,
        instrumentId: fx.instrumentId,
        side: 'BUY',
        qty: reserveUnits,
        displaySize: clipUnits,
        price: bidPx,
        tag: tag,
      ),
    );
  }
  // Ask: sell local currency at the ceiling (board: at parity) — CB can print
  // its own currency.
  final askPx = fx.regime == 'CURRENCY_BOARD' ? fx.pegRate : fx.ceilingPrice;
  final askUnits = fx.defenseClipNotional / askPx;
  submitOrder(
    w,
    IcebergOrderRequest(
      accountId: cbId,
      instrumentId: fx.instrumentId,
      side: 'SELL',
      qty: askUnits * 20,
      displaySize: askUnits,
      price: askPx,
      tag: tag,
    ),
  );
}

void snapPeg(WorldState w, Economy econ) {
  final fx = econ.fx;
  if (fx == null || fx.snapped) return;
  final book = w.books[fx.instrumentId];
  if (book != null) cancelAllForAccount(book, econ.centralBankAccountId);
  fx
    ..regime = 'FREE_FLOATING'
    ..snapped = true
    ..snapTick = w.tick;
  econ.policyMode = 'TAYLOR';
  w.counters.pegSnaps += 1;
  emit(
    w,
    'PEG_SNAP',
    '${econ.currency} PEG BROKEN — reserves exhausted '
        '(${jsFixed(fx.reserves, 0)} left). ${econ.currency} now '
        'free-floating.',
    {'economyId': econ.id, 'reserves': fx.reserves, 'floor': fx.floorPrice},
    'critical',
  );
}

/// Finite-reserve guard used by the matching engine: a CB defense order can
/// only fill what the CB can still pay for.
double cbCanFill(WorldState w, RestingOrder resting, double qty, double price) {
  if (resting.tag != 'PEG_DEFENSE' && resting.tag != 'CURRENCY_BOARD') {
    return qty;
  }
  if (resting.side != 'BUY') {
    if (resting.tag == 'PEG_DEFENSE') {
      for (final e in w.economies.values) {
        final efx = e.fx;
        if (efx != null &&
            e.centralBankAccountId == resting.accountId &&
            efx.regime != 'PEGGED') {
          return 0;
        }
      }
    }
    return qty;
  }
  final acct = w.accounts[resting.accountId];
  if (acct == null || price <= 0) return 0;
  return math.max(0, math.min(qty, acct.cash / price));
}

/// Track M0 when the CB trades its own currency (board/peg fills).
void onFxFill(
  WorldState w,
  String instrumentId,
  String buyAccountId,
  String sellAccountId,
  double qty,
) {
  for (final e in w.economies.values) {
    final fx = e.fx;
    if (fx == null || fx.instrumentId != instrumentId) continue;
    if (buyAccountId == e.centralBankAccountId) {
      fx.m0Supply = math.max(0, fx.m0Supply - qty);
    }
    if (sellAccountId == e.centralBankAccountId) fx.m0Supply += qty;
    syncReserves(w, e);
    // TS then does `if (regime === 'CURRENCY_BOARD') fx.pegRate = fx.pegRate;`
    // (a no-op; board reserves track M0 × peg, interest income keeps it
    // slightly over-backed).
  }
}

/// Board backing ratio = reserves / (M0 × peg). ≥ 1 means fully backed.
double backingRatio(FxRegimeState fx) {
  final need = fx.m0Supply * fx.pegRate;
  return need > 0 ? fx.reserves / need : double.infinity;
}
