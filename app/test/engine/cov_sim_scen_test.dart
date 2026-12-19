// Coverage tests: every preset builds, runs to the end and reaches its crisis.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/save/save_manager.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/scenarios/schema.dart';
import 'package:margin_call/engine/sim/engine.dart';

void main() {
  test('registry lists the five presets in order', () {
    expect(scenarios.map((s) => s.id).toList(), [
      'crash-1929',
      'black-wednesday-1992',
      'subprime-2008',
      'negative-oil-2020',
      'gamma-squeeze-2021',
    ]);
  });

  for (final def in scenarios) {
    test('${def.id}: runs to the end and reaches its crisis', () {
      final w = def.build();
      expect(w.scenarioId, def.id);
      expect(w.tick, 0);
      expect(w.durationTicks, def.durationTicks);
      run(w, def.durationTicks + 10);
      expect(w.tick, def.durationTicks);
      final reached = crisisReached(w, def);
      for (final o in def.objectives) {
        expect(reached[o.id], isTrue, reason: '${def.id} ${o.id}');
      }
      expect(w.timeline.every((e) => e.fired), isTrue);
    });

    test('${def.id}: seeded builds are reproducible and seed matters', () {
      final n = math.min(def.durationTicks, 60);
      final a = def.build(5);
      final b = def.build(5);
      final c = def.build(6);
      expect(a.seed, 5);
      run(a, n);
      run(b, n);
      run(c, n);
      expect(worldHash(a), worldHash(b));
      expect(worldHash(a), isNot(worldHash(c)));
    });
  }

  test('presets contain the agent kinds the engine special-cases', () {
    final kinds = <String>{};
    for (final def in scenarios) {
      for (final a in def.build().agents) {
        kinds.add(a.runtimeType.toString());
      }
    }
    expect(
      kinds,
      containsAll([
        (CentralBankDeskState).toString(),
        (OptionsDeltaHedgerState).toString(),
        (MarketMakerState).toString(),
        (MomentumChaserState).toString(),
        (CommercialBankAIState).toString(),
      ]),
    );
  });
}
