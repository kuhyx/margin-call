// Port of packages/engine/test/scenarios.test.ts and api.test.ts.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/engine.dart' as engine;
import 'package:margin_call/engine/save/save_manager.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/scenarios/schema.dart';
import 'package:margin_call/engine/sim/engine.dart';

void main() {
  group('historical crisis presets', () {
    test('registry contains the five presets', () {
      expect(scenarios.map((s) => s.id).toList()..sort(), [
        'black-wednesday-1992',
        'crash-1929',
        'gamma-squeeze-2021',
        'negative-oil-2020',
        'subprime-2008',
      ]);
      expect(getScenario('crash-1929')?.year, 1929);
      expect(getScenario('nope'), isNull);
    });

    for (final def in scenarios) {
      test('${def.id}: crisis mechanics fire', () {
        final w = def.build();
        run(w, def.durationTicks);
        final reached = crisisReached(w, def);
        for (final o in def.objectives) {
          expect(reached[o.id], isTrue, reason: '${def.id} ${o.id}');
        }
        for (final b in w.books.values) {
          final p = b.lastPrice;
          if (p != null) expect(p.isFinite, isTrue);
        }
      });
    }
  });

  group('determinism', () {
    for (final def in scenarios) {
      test(
        '${def.id}: same seed => identical world; save/load is seamless',
        () {
          final n = math.min(def.durationTicks, 200);
          final half = n ~/ 2;

          final a = def.build(7);
          run(a, n);
          final b = def.build(7);
          run(b, n);
          expect(worldHash(a), worldHash(b));

          final c = def.build(7);
          run(c, half);
          final mgr = SaveManager()..save(c, 'slot1', 'mid');
          final restored = mgr.load('slot1');
          run(restored, n - half);
          expect(restored.counters.toJson(), a.counters.toJson());
          expect(worldHash(restored), worldHash(a));
        },
      );
    }

    test('rejects a tampered save', () {
      final w = scenarios.first.build();
      final f = jsonDecode(serializeWorld(w)) as Map<String, dynamic>;
      f['state'] = (f['state'] as String).replaceFirst('"tick":0', '"tick":1');
      expect(
        () => deserializeWorld(jsonEncode(f)),
        throwsA(isA<EngineError>()),
      );
    });
  });

  group('public API barrel', () {
    test('drives a scenario end to end through the barrel', () {
      final w = engine.getScenario('gamma-squeeze-2021')!.build();
      engine.run(w, 16);
      expect(w.tick, 16);
      final mgr = engine.SaveManager()..save(w, 'a');
      expect(engine.worldHash(mgr.load('a')), engine.worldHash(w));
    });
  });
}
