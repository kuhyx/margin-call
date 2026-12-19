/**
 * Deterministic tick loop. One call to `step(w)` advances exactly one hour.
 * Order of operations per tick:
 *   1. scripted timeline shocks      2. daily macro, policy, property & mortgages
 *   3. interest / borrow fees / coupons / premiums / storage
 *   4. agents act (seeded shuffle)   5. maintenance-margin checks (forced MARKET orders)
 *   6. expiries (options, futures)   7. quarter-end accounting
 */
import { TICKS_PER_DAY, TICKS_PER_QUARTER, isDayStart } from '../core/clock';
import { shuffleInPlace } from '../core/rng';
import type { WorldState } from '../core/types';
import { emit } from '../core/world';
import { stepAgent } from '../agents/agents';
import { runMarginChecks } from '../accounts/margin';
import { resetDailyStats, setExchangeHooks } from '../market/exchange';
import { setPolicyRate, stepEconomyDay } from '../macro/centralBank';
import { cbCanFill, onFxFill } from '../macro/fx';
import { accrueBankFunding, accrueInterest, syncCallLoans } from '../instruments/credit';
import { accrueCdsPremiums } from '../instruments/cds';
import { accrueSwaps } from '../instruments/swaps';
import { commodityTick, settleExpiringFutures } from '../instruments/commodityMath';
import { expireOptions, updateRealizedVols } from '../instruments/optionsMath';
import { accrueMbsCoupons, reviewMbsRatings, stepMortgagePoolDay, stepPropertyMarketDay } from '../instruments/realEstate';
import { bondCashflows, runQuarterEnd } from '../corporate/accounting';
import { applyTimelineAction } from './timeline';

let hooksInstalled = false;
export function installHooks(): void {
  if (hooksInstalled) return;
  hooksInstalled = true;
  setExchangeHooks({
    canFill: cbCanFill,
    onFill: (w, f) => onFxFill(w, f.instrumentId, f.buyAccountId, f.sellAccountId, f.qty),
  });
}

export function step(w: WorldState): void {
  installHooks();
  w.tick += 1;
  const t = w.tick;
  for (const ev of w.timeline) {
    if (ev.fired || ev.tick > t) continue;
    ev.fired = true;
    applyTimelineAction(w, ev.action);
    if (ev.headline) emit(w, 'SCENARIO', ev.headline, { tick: t }, 'warn');
  }
  if (isDayStart(t)) {
    resetDailyStats(w);
    for (const e of Object.values(w.economies)) {
      stepEconomyDay(w, e);
      setPolicyRate(w, e);
    }
    for (const pm of Object.values(w.propertyMarkets)) {
      const e = w.economies[pm.economyId];
      if (e) stepPropertyMarketDay(w, pm, e);
    }
    for (const p of Object.values(w.mortgagePools)) stepMortgagePoolDay(w, p);
    if (t % (TICKS_PER_DAY * 5) === 0) reviewMbsRatings(w);
  }
  syncCallLoans(w);
  accrueInterest(w);
  accrueBankFunding(w);
  accrueCdsPremiums(w);
  accrueSwaps(w);
  accrueMbsCoupons(w);
  commodityTick(w);

  const order = shuffleInPlace(w.rng, w.agents.map((_, i) => i));
  // Central-bank desks always refresh first, delta hedgers always last (they react to the tick's flow).
  const rank = (i: number): number => {
    const k = w.agents[i]!.kind;
    return k === 'CentralBankDesk' ? 0 : k === 'OptionsDeltaHedger' ? 2 : 1;
  };
  order.sort((a, b) => rank(a) - rank(b));
  for (const i of order) stepAgent(w, w.agents[i]!);

  runMarginChecks(w);
  syncCallLoans(w);
  updateRealizedVols(w);
  expireOptions(w);
  settleExpiringFutures(w);
  if (t % TICKS_PER_QUARTER === 0) {
    bondCashflows(w);
    runQuarterEnd(w);
  }
}

export function run(w: WorldState, ticks: number, onTick?: (w: WorldState) => void): void {
  for (let i = 0; i < ticks; i++) {
    if (w.tick >= w.durationTicks) return;
    step(w);
    onTick?.(w);
  }
}
