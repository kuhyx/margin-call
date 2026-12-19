/// Macro block: IS/Phillips dynamics + central bank reaction function.
///
///   r_base = r_neutral + π + 0.5·(π − π*) + 0.5·output_gap   (modified Taylor
///   rule)
///
/// The Taylor rate is overridden while the CB defends a peg (PEG_DEFENSE) or a
/// scenario pins policy (MANUAL). Sustained extreme rates feed back through
/// the IS curve (output-gap contraction) and the mortgage book (default
/// spikes).
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';

/// TS takes `Pick<Economy, 'neutralRate' | 'inflation' | 'targetInflation' |
/// 'outputGap'>`; here the picked fields are named parameters.
double taylorRate({
  required double neutralRate,
  required double inflation,
  required double targetInflation,
  required double outputGap,
}) {
  return neutralRate +
      inflation +
      0.5 * (inflation - targetInflation) +
      0.5 * outputGap;
}

/// Commercial lending rate transmission:
/// r_loan = r_base + borrower_credit_spread.
double loanRate(double baseRate, double creditSpread) =>
    baseRate + creditSpread;

/// Advance the real economy by one day (called on day boundaries).
void stepEconomyDay(WorldState w, Economy e) {
  const dt = ticksPerDay / ticksPerYear;
  final realRateGap = e.baseRate - e.inflation - e.neutralRate;
  final dGap =
      -e.gapPersistence * e.outputGap -
      e.rateSensitivity * realRateGap +
      e.demandShock +
      e.creditImpulse;
  e.outputGap = clamp(e.outputGap + dGap * dt, -0.5, 0.25);
  e.inflation = clamp(
    e.inflation +
        e.phillipsSlope * e.outputGap * dt +
        0.15 * (e.targetInflation - e.inflation) * dt * 0.1,
    -0.15,
    0.5,
  );
  e.potentialGdp *= 1 + e.potentialGrowth * dt;
  e.gdp = e.potentialGdp * (1 + e.outputGap);
  e.creditImpulse *= fdExp(-1.5 * dt);
}

/// Policy decision (daily). Peg-defense logic lives here; reserve accounting
/// lives in fx.dart.
void setPolicyRate(WorldState w, Economy e) {
  e.taylorRate = taylorRate(
    neutralRate: e.neutralRate,
    inflation: e.inflation,
    targetInflation: e.targetInflation,
    outputGap: e.outputGap,
  );
  final fx = e.fx;
  if (fx != null && fx.regime == 'PEGGED' && !fx.defenseAbandoned) {
    final reserveFrac = fx.initialReserves > 0
        ? fx.reserves / fx.initialReserves
        : 1.0;
    if (e.policyMode != 'PEG_DEFENSE' &&
        reserveFrac < fx.defenseTriggerReserveFraction) {
      e.policyMode = 'PEG_DEFENSE';
      emit(
        w,
        'PEG_DEFENSE_HIKE',
        '${e.name} central bank hikes to ${jsFixed(fx.defenseRate * 100, 1)}% '
            'to defend the ${e.currency} floor (reserves '
            '${jsFixed(reserveFrac * 100, 0)}% of initial)',
        {
          'economyId': e.id,
          'rate': fx.defenseRate,
          'reserveFraction': reserveFrac,
        },
        'critical',
      );
    }
    if (e.policyMode == 'PEG_DEFENSE') {
      fx.defenseTicks += ticksPerDay;
      if (e.outputGap < fx.painThresholdOutputGap ||
          fx.defenseTicks >= fx.maxDefenseTicks) {
        fx.defenseAbandoned = true;
        e.policyMode = 'TAYLOR';
        emit(
          w,
          'PEG_DEFENSE_ABANDONED',
          '${e.name} abandons emergency rates: output gap '
              '${jsFixed(e.outputGap * 100, 1)}%, mortgage pain unsustainable',
          {'economyId': e.id, 'outputGap': e.outputGap},
          'critical',
        );
      }
    }
  }
  double target;
  switch (e.policyMode) {
    case 'PEG_DEFENSE':
      target = fx?.defenseRate ?? e.taylorRate;
      e.baseRate = target; // emergency moves are immediate
    case 'MANUAL':
      target = e.manualRate;
      e.baseRate += (target - e.baseRate) * clamp(e.rateSmoothing * 4, 0, 1);
    default:
      target = math.max(e.rateFloor, e.taylorRate);
      e.baseRate += (target - e.baseRate) * clamp(e.rateSmoothing, 0, 1);
  }
  e.baseRate = math.max(e.rateFloor, e.baseRate);
}

double averageMortgageRate(WorldState w, Economy e) {
  double num = 0;
  double den = 0;
  for (final p in w.mortgagePools.values) {
    if (p.economyId != e.id || p.principal <= 0) continue;
    final r =
        p.variableShare * loanRate(e.baseRate, p.spread) +
        (1 - p.variableShare) * p.fixedRate;
    num += r * p.principal;
    den += p.principal;
  }
  return den > 0 ? num / den : e.baseRate + 0.02;
}
