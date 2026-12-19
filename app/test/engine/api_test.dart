// Port of packages/engine/test/api.test.ts.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart' as engine;

void main() {
  group('public API barrel', () {
    test('drives a scenario end to end through the barrel', () {
      final def = engine.getScenario('gamma-squeeze-2021')!;
      final w = def.build();
      engine.run(w, 16);
      expect(w.tick, 16);
      final mgr = engine.SaveManager();
      mgr.save(w, 'a');
      expect(engine.worldHash(mgr.load('a')), engine.worldHash(w));
      expect(engine.dispatch, isA<Function>());
      expect(engine.blackScholes, isA<Function>());
    });
  });
}
