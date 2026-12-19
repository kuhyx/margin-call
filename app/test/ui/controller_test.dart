import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/controller.dart';

void main() {
  test('starts empty; unknown scenario throws', () {
    final sim = SimController();
    expect(sim.world, isNull);
    expect(sim.snapshot, isNull);
    expect(sim.running, isFalse);
    expect(sim.tps, 8);
    sim.play(); // no world: ignored
    expect(sim.running, isFalse);
    expect(() => sim.loadScenario('nope'), throwsArgumentError);
    sim.dispose();
  });

  test('load, select, run, save and load the save back', () {
    final sim = SimController()..loadScenario('crash-1929', 7);
    var notified = 0;
    sim.addListener(() => notified++);
    expect(sim.world!.tick, 0);
    final first = sim.snapshot!.selected!;
    final other = sim.snapshot!.instruments.last.id;
    sim.select(other);
    expect(sim.snapshot!.selected, other);
    expect(sim.snapshot!.selected, isNot(first));
    final r = sim.run(
      OrderCommand(MarketOrderLoose(instrumentId: other, side: 'BUY', qty: 1)),
    );
    expect(r.ok, isTrue);
    sim.advance(3);
    expect(sim.world!.tick, 3);
    final data = sim.save();
    sim.loadScenario('negative-oil-2020');
    expect(sim.world!.scenarioId, 'negative-oil-2020');
    sim.loadSave(data);
    expect(sim.world!.tick, 3);
    expect(sim.world!.scenarioId, 'crash-1929');
    expect(sim.snapshot!.selected, isNot(other)); // selection reset
    expect(() => sim.loadSave('{'), throwsA(isA<EngineError>()));
    expect(notified, greaterThan(4));
    sim.dispose();
  });

  test('speed cycle and labels', () {
    expect(nextSpeed(speeds.last.$2), speeds.first.$2);
    expect(nextSpeed(999), speeds.first.$2);
    expect(speedLabel(speeds.first.$2), speeds.first.$1);
    expect(speedLabel(3), '3/s');
  });

  test('setSpeed clamps to 1..240', () {
    final sim = SimController()..setSpeed(0);
    expect(sim.tps, 1);
    sim.setSpeed(1000);
    expect(sim.tps, 240);
    sim.setSpeed(24);
    expect(sim.tps, 24);
    sim.dispose();
  });

  testWidgets('play advances on the timer; pause stops it', (tester) async {
    final sim = SimController()
      ..loadScenario('crash-1929')
      ..setSpeed(8)
      ..play();
    expect(sim.running, isTrue);
    sim.play(); // already running: ignored
    // 8 tps at 100 ms frames = 0.8 ticks per frame.
    await tester.pump(SimController.frame);
    expect(sim.world!.tick, 0);
    await tester.pump(SimController.frame);
    expect(sim.world!.tick, 1);
    await tester.pump(SimController.frame * 8);
    expect(sim.world!.tick, 8);
    sim.pause();
    expect(sim.running, isFalse);
    sim.pause(); // already paused: no-op
    await tester.pump(const Duration(seconds: 1));
    expect(sim.world!.tick, 8);
    sim.dispose();
  });

  testWidgets('the end of the scenario pauses and blocks play', (tester) async {
    final sim = SimController()..loadScenario('negative-oil-2020');
    final w = sim.world!;
    w.tick = w.durationTicks - 2;
    sim
      ..setSpeed(240)
      ..play();
    await tester.pump(SimController.frame);
    expect(w.tick, w.durationTicks);
    expect(sim.running, isFalse);
    expect(sim.snapshot!.done, isTrue);
    sim
      ..advance(5) // stays at the end
      ..play();
    expect(w.tick, w.durationTicks);
    expect(sim.running, isFalse);
    sim.dispose();
  });

  testWidgets('dispose cancels a running timer', (tester) async {
    SimController()
      ..loadScenario('crash-1929')
      ..play()
      ..dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}
