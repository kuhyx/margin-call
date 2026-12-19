/// Deterministic tick loop. One call to `step(w)` advances exactly one hour.
/// Order of operations per tick:
///   1. scripted timeline shocks      2. daily macro, policy, property &
///      mortgages
///   3. interest / borrow fees / coupons / premiums / storage
///   4. agents act (seeded shuffle)   5. maintenance-margin checks (forced
///      MARKET orders)
///   6. expiries (options, futures)   7. quarter-end accounting
library;

import 'package:margin_call/engine/accounts/margin.dart';
import 'package:margin_call/engine/agents/agents.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/rng.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/instruments/real_estate.dart';
import 'package:margin_call/engine/instruments/swaps.dart';
import 'package:margin_call/engine/macro/central_bank.dart';
import 'package:margin_call/engine/macro/fx.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/sim/timeline.dart';

bool _hooksInstalled = false;

void installHooks() {
  if (_hooksInstalled) return;
  _hooksInstalled = true;
  setExchangeHooks(
    canFill: cbCanFill,
    onFill: (w, f) =>
        onFxFill(w, f.instrumentId, f.buyAccountId, f.sellAccountId, f.qty),
  );
}

void step(WorldState w) {
  installHooks();
  w.tick += 1;
  final t = w.tick;
  for (final ev in w.timeline) {
    if (ev.fired || ev.tick > t) continue;
    ev.fired = true;
    applyTimelineAction(w, ev.action);
    final headline = ev.headline;
    if (headline != null && headline.isNotEmpty) {
      emit(w, 'SCENARIO', headline, {'tick': t}, 'warn');
    }
  }
  if (isDayStart(t)) {
    resetDailyStats(w);
    for (final e in w.economies.values) {
      stepEconomyDay(w, e);
      setPolicyRate(w, e);
    }
    for (final pm in w.propertyMarkets.values) {
      final e = w.economies[pm.economyId];
      if (e != null) stepPropertyMarketDay(w, pm, e);
    }
    for (final p in w.mortgagePools.values) {
      stepMortgagePoolDay(w, p);
    }
    if (t % (ticksPerDay * 5) == 0) reviewMbsRatings(w);
  }
  syncCallLoans(w);
  accrueInterest(w);
  accrueBankFunding(w);
  accrueCdsPremiums(w);
  accrueSwaps(w);
  accrueMbsCoupons(w);
  commodityTick(w);

  final order = shuffleInPlace(w.rng, [
    for (var i = 0; i < w.agents.length; i++) i,
  ]);
  // Central-bank desks always refresh first, delta hedgers always last (they
  // react to the tick's flow).
  int rank(int i) {
    final ag = w.agents[i];
    return ag is CentralBankDeskState
        ? 0
        : ag is OptionsDeltaHedgerState
        ? 2
        : 1;
  }

  stableSort(order, (a, b) => cmpNum(rank(a), rank(b)));
  for (final i in order) {
    stepAgent(w, w.agents[i]);
  }

  runMarginChecks(w);
  syncCallLoans(w);
  updateRealizedVols(w);
  expireOptions(w);
  settleExpiringFutures(w);
  if (t % ticksPerQuarter == 0) {
    bondCashflows(w);
    runQuarterEnd(w);
  }
}

void run(WorldState w, int ticks, [void Function(WorldState w)? onTick]) {
  for (var i = 0; i < ticks; i++) {
    if (w.tick >= w.durationTicks) return;
    step(w);
    onTick?.call(w);
  }
}
