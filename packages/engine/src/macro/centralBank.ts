/**
 * Macro block: IS/Phillips dynamics + central bank reaction function.
 *
 *   r_base = r_neutral + π + 0.5·(π − π*) + 0.5·output_gap         (modified Taylor rule)
 *
 * The Taylor rate is overridden while the CB defends a peg (PEG_DEFENSE) or a
 * scenario pins policy (MANUAL). Sustained extreme rates feed back through the
 * IS curve (output-gap contraction) and the mortgage book (default spikes).
 */
import { TICKS_PER_DAY, TICKS_PER_YEAR } from '../core/clock';
import { clamp } from '../core/math';
import type { Economy, WorldState } from '../core/types';
import { emit } from '../core/world';
import { fdExp } from '../core/fdmath';

export function taylorRate(e: Pick<Economy, 'neutralRate' | 'inflation' | 'targetInflation' | 'outputGap'>): number {
  return e.neutralRate + e.inflation + 0.5 * (e.inflation - e.targetInflation) + 0.5 * e.outputGap;
}

/** Commercial lending rate transmission: r_loan = r_base + borrower_credit_spread. */
export const loanRate = (baseRate: number, creditSpread: number): number => baseRate + creditSpread;

/** Advance the real economy by one day (called on day boundaries). */
export function stepEconomyDay(w: WorldState, e: Economy): void {
  const dt = TICKS_PER_DAY / TICKS_PER_YEAR;
  const realRateGap = e.baseRate - e.inflation - e.neutralRate;
  const dGap =
    -e.gapPersistence * e.outputGap - e.rateSensitivity * realRateGap + e.demandShock + e.creditImpulse;
  e.outputGap = clamp(e.outputGap + dGap * dt, -0.5, 0.25);
  e.inflation = clamp(e.inflation + e.phillipsSlope * e.outputGap * dt + 0.15 * (e.targetInflation - e.inflation) * dt * 0.1, -0.15, 0.5);
  e.potentialGdp *= 1 + e.potentialGrowth * dt;
  e.gdp = e.potentialGdp * (1 + e.outputGap);
  e.creditImpulse *= fdExp(-1.5 * dt);
}

/** Policy decision (daily). Peg-defense logic lives here; reserve accounting lives in fx.ts. */
export function setPolicyRate(w: WorldState, e: Economy): void {
  e.taylorRate = taylorRate(e);
  const fx = e.fx;
  if (fx && fx.regime === 'PEGGED' && !fx.defenseAbandoned) {
    const reserveFrac = fx.initialReserves > 0 ? fx.reserves / fx.initialReserves : 1;
    if (e.policyMode !== 'PEG_DEFENSE' && reserveFrac < fx.defenseTriggerReserveFraction) {
      e.policyMode = 'PEG_DEFENSE';
      emit(
        w,
        'PEG_DEFENSE_HIKE',
        `${e.name} central bank hikes to ${(fx.defenseRate * 100).toFixed(1)}% to defend the ${e.currency} floor (reserves ${(reserveFrac * 100).toFixed(0)}% of initial)`,
        { economyId: e.id, rate: fx.defenseRate, reserveFraction: reserveFrac },
        'critical',
      );
    }
    if (e.policyMode === 'PEG_DEFENSE') {
      fx.defenseTicks += TICKS_PER_DAY;
      if (e.outputGap < fx.painThresholdOutputGap || fx.defenseTicks >= fx.maxDefenseTicks) {
        fx.defenseAbandoned = true;
        e.policyMode = 'TAYLOR';
        emit(
          w,
          'PEG_DEFENSE_ABANDONED',
          `${e.name} abandons emergency rates: output gap ${(e.outputGap * 100).toFixed(1)}%, mortgage pain unsustainable`,
          { economyId: e.id, outputGap: e.outputGap },
          'critical',
        );
      }
    }
  }
  let target: number;
  switch (e.policyMode) {
    case 'PEG_DEFENSE':
      target = fx?.defenseRate ?? e.taylorRate;
      e.baseRate = target; // emergency moves are immediate
      break;
    case 'MANUAL':
      target = e.manualRate;
      e.baseRate += (target - e.baseRate) * clamp(e.rateSmoothing * 4, 0, 1);
      break;
    default:
      target = Math.max(e.rateFloor, e.taylorRate);
      e.baseRate += (target - e.baseRate) * clamp(e.rateSmoothing, 0, 1);
  }
  e.baseRate = Math.max(e.rateFloor, e.baseRate);
}

export function averageMortgageRate(w: WorldState, e: Economy): number {
  let num = 0;
  let den = 0;
  for (const p of Object.values(w.mortgagePools)) {
    if (p.economyId !== e.id || p.principal <= 0) continue;
    const r = p.variableShare * loanRate(e.baseRate, p.spread) + (1 - p.variableShare) * p.fixedRate;
    num += r * p.principal;
    den += p.principal;
  }
  return den > 0 ? num / den : e.baseRate + 0.02;
}
