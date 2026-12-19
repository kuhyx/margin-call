import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/macro/central_bank.dart';

import 'cov_inst_realestate_test.dart' show addPool;
import 'cov_inst_world.dart';

Iterable<SimEvent> events(WorldState w, String type) =>
    w.events.where((e) => e.type == type);

void main() {
  test('taylorRate and loanRate formulas', () {
    expect(
      taylorRate(
        neutralRate: 0.02,
        inflation: 0.04,
        targetInflation: 0.02,
        outputGap: -0.03,
      ),
      closeTo(0.02 + 0.04 + 0.5 * 0.02 + 0.5 * -0.03, 1e-15),
    );
    expect(
      taylorRate(
        neutralRate: 0.015,
        inflation: 0.02,
        targetInflation: 0.02,
        outputGap: 0,
      ),
      closeTo(0.035, 1e-15),
    );
    expect(loanRate(0.04, 0.03), closeTo(0.07, 1e-15));
  });

  test('stepEconomyDay: IS curve, Phillips curve, potential GDP', () {
    final w = instWorld().w;
    final e = w.economies['US']!
      ..outputGap = 0.02
      ..inflation = 0.03
      ..demandShock = 0.01
      ..creditImpulse = 0.04;
    const dt = ticksPerDay / ticksPerYear;
    final realGap = e.baseRate - e.inflation - e.neutralRate;
    final dGap = -0.5 * 0.02 - e.rateSensitivity * realGap + 0.01 + 0.04;
    final gap = 0.02 + dGap * dt;
    final infl =
        0.03 + e.phillipsSlope * gap * dt + 0.15 * (0.02 - 0.03) * dt * 0.1;
    final pot = e.potentialGdp * (1 + e.potentialGrowth * dt);
    stepEconomyDay(w, e);
    expect(e.outputGap, closeTo(gap, 1e-15));
    expect(e.inflation, closeTo(infl, 1e-15));
    expect(e.potentialGdp, closeTo(pot, 1e-9));
    expect(e.gdp, closeTo(pot * (1 + gap), 1e-9));
    expect(e.creditImpulse, closeTo(0.04 * fdExp(-1.5 * dt), 1e-15));
  });

  test('stepEconomyDay clamps the gap and inflation', () {
    final w = instWorld().w;
    final e = w.economies['US']!
      ..outputGap = -0.5
      ..demandShock = -1e6
      ..inflation = -0.15;
    stepEconomyDay(w, e);
    expect(e.outputGap, -0.5);
    expect(e.inflation, -0.15); // Phillips drag clamps at the floor
    e
      ..demandShock = 1e6
      ..phillipsSlope = 1e6;
    stepEconomyDay(w, e);
    expect(e.outputGap, 0.25);
    expect(e.inflation, 0.5);
  });

  group('setPolicyRate', () {
    test('TAYLOR mode smooths toward the rule and respects the floor', () {
      final w = instWorld().w;
      final e = w.economies['US']!
        ..inflation = 0.03
        ..outputGap = -0.02;
      const taylor = 0.015 + 0.03 + 0.5 * 0.01 + 0.5 * -0.02;
      setPolicyRate(w, e);
      expect(e.taylorRate, closeTo(taylor, 1e-15));
      expect(e.baseRate, closeTo(0.04 + (taylor - 0.04) * 0.1, 1e-15));
      expect(e.policyMode, 'TAYLOR');
      // Rule below the floor: the floor binds and the rate converges to it.
      e
        ..rateFloor = 0.05
        ..baseRate = 0.06;
      setPolicyRate(w, e);
      expect(e.baseRate, closeTo(0.06 + (0.05 - 0.06) * 0.1, 1e-15));
      e.baseRate = 0.01; // below the floor: clamped up
      setPolicyRate(w, e);
      expect(e.baseRate, closeTo(0.05, 1e-12));
    });

    test('MANUAL mode moves 4x faster toward the pinned rate', () {
      final w = instWorld().w;
      final e = w.economies['US']!
        ..policyMode = 'MANUAL'
        ..manualRate = 0.08
        ..rateSmoothing = 0.1;
      setPolicyRate(w, e);
      expect(e.baseRate, closeTo(0.04 + 0.04 * 0.4, 1e-15));
      e.rateSmoothing = 0.5; // 4x smoothing is clamped to 1
      setPolicyRate(w, e);
      expect(e.baseRate, closeTo(0.08, 1e-15));
    });

    test('non-pegged and abandoned fx regimes never enter PEG_DEFENSE', () {
      final r = instWorld();
      final eu = r.w.economies['EU']!;
      eu.fx!.reserves = 0;
      eu.fx!.defenseAbandoned = true;
      setPolicyRate(r.w, eu);
      expect(eu.policyMode, 'TAYLOR');
      eu.fx!
        ..defenseAbandoned = false
        ..regime = 'CURRENCY_BOARD';
      setPolicyRate(r.w, eu);
      expect(eu.policyMode, 'TAYLOR');
      expect(r.w.events, isEmpty);
    });

    test('peg defense: hike, immediate rate, then abandonment', () {
      final r = instWorld();
      final w = r.w;
      final eu = w.economies['EU']!;
      final fx = eu.fx!..reserves = 400000; // 40% of initial < 50% trigger
      setPolicyRate(w, eu);
      expect(eu.policyMode, 'PEG_DEFENSE');
      expect(eu.baseRate, 0.2);
      expect(fx.defenseTicks, ticksPerDay);
      expect(fx.defenseAbandoned, isFalse);
      final hike = events(w, 'PEG_DEFENSE_HIKE').single;
      expect(hike.severity, 'critical');
      expect(hike.headline, contains('hikes to 20.0% to defend the EUR floor'));
      expect(hike.headline, contains('(reserves 40% of initial)'));
      // Already in defense: no second hike event, ticks keep counting.
      setPolicyRate(w, eu);
      expect(events(w, 'PEG_DEFENSE_HIKE').length, 1);
      expect(fx.defenseTicks, 2 * ticksPerDay);
      // Output gap past the pain threshold abandons the defense.
      eu.outputGap = -0.06;
      setPolicyRate(w, eu);
      expect(fx.defenseAbandoned, isTrue);
      expect(eu.policyMode, 'TAYLOR');
      final ab = events(w, 'PEG_DEFENSE_ABANDONED').single;
      expect(ab.severity, 'critical');
      expect(ab.headline, contains('output gap -6.0%'));
      // Taylor decay from the emergency rate (smoothing 10%).
      final t = eu.taylorRate;
      expect(eu.baseRate, closeTo(0.2 + (math.max(0, t) - 0.2) * 0.1, 1e-12));
      // Once abandoned, low reserves never re-trigger it.
      setPolicyRate(w, eu);
      expect(events(w, 'PEG_DEFENSE_HIKE').length, 1);
    });

    test('defense also ends after maxDefenseTicks; zero initial reserves', () {
      final r = instWorld();
      final w = r.w;
      final eu = w.economies['EU']!;
      final fx = eu.fx!..reserves = 100;
      fx.defenseTicks = fx.maxDefenseTicks - ticksPerDay;
      setPolicyRate(w, eu); // enters defense and exhausts the budget at once
      expect(fx.defenseAbandoned, isTrue);
      expect(eu.policyMode, 'TAYLOR');
      expect(events(w, 'PEG_DEFENSE_HIKE').length, 1);
      expect(events(w, 'PEG_DEFENSE_ABANDONED').length, 1);
      // initialReserves == 0 -> fraction 1.0, never below the trigger.
      final r2 = instWorld();
      final eu2 = r2.w.economies['EU']!;
      eu2.fx!.initialReserves = 0;
      eu2.fx!.reserves = 0;
      setPolicyRate(r2.w, eu2);
      expect(eu2.policyMode, 'TAYLOR');
    });

    test('PEG_DEFENSE without an fx block falls back to the Taylor rate', () {
      final w = instWorld().w;
      final us = w.economies['US']!..policyMode = 'PEG_DEFENSE';
      setPolicyRate(w, us);
      expect(us.baseRate, us.taylorRate);
    });
  });

  test('averageMortgageRate weights pools by principal', () {
    final r = instWorld();
    final us = r.w.economies['US']!;
    expect(averageMortgageRate(r.w, us), closeTo(0.04 + 0.02, 1e-15));
    final pool = addPool(r);
    // 50% variable at base + spread (6%), 50% fixed at 7%.
    expect(
      averageMortgageRate(r.w, us),
      closeTo(0.5 * 0.06 + 0.5 * 0.07, 1e-15),
    );
    pool.principal = 0; // repaid pools are ignored
    expect(averageMortgageRate(r.w, us), closeTo(0.06, 1e-15));
    pool
      ..principal = 100
      ..economyId = 'EU'; // other economy ignored
    expect(averageMortgageRate(r.w, us), closeTo(0.06, 1e-15));
    expect(
      averageMortgageRate(r.w, r.w.economies['EU']!),
      closeTo(0.5 * (0.02 + 0.02) + 0.5 * 0.07, 1e-15),
    );
  });
}
