// The noise trader: everyday flow that ignores price and leans back to the
// holding it started with, so it trades without moving the price on balance.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/agents/agents.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/schema.dart';

import 'cov_mkt_exchange_test.dart' as ex;

NoiseTraderState noise({double p = 1, double dev = 100}) => noiseAgent(
  'N',
  'ACC:A',
  [ex.eq, 'EQ:NONE'],
  orderProbability: p,
  clip: 10,
  maxDeviation: dev,
) as NoiseTraderState;

/// A world with two-way quotes at 9.9/10.1 from C.
WorldState quoted() {
  final w = ex.world();
  submitOrder(w, ex.lim('C', 'BUY', 5000, 9.9));
  submitOrder(w, ex.lim('C', 'SELL', 5000, 10.1));
  return w;
}

double held(WorldState w) => w.accounts['ACC:A']!.positions[ex.eq]!.qty;

void main() {
  test('defaults: even odds, mean clip 100', () {
    final a = noiseAgent('N', 'ACC:A', [ex.eq]) as NoiseTraderState;
    expect(a.kind, 'NoiseTrader');
    expect(a.orderProbability, 0.5);
    expect(a.clip, 100);
    expect(a.maxDeviation, 1000);
  });

  test('saves and loads', () {
    final a = noise()..baseline[ex.eq] = 5;
    final b = AgentState.fromJson(a.toJson()) as NoiseTraderState;
    expect(b.toJson(), a.toJson());
    expect(b.baseline[ex.eq], 5);
  });

  test('remembers where it started and trades a clip of 5..15', () {
    final w = quoted();
    final a = noise();
    stepAgent(w, a);
    expect(a.baseline[ex.eq], 10000);
    final moved = (held(w) - 10000).abs();
    expect(moved, inInclusiveRange(5, 15));
  });

  test('at its limit it only trades back toward the start', () {
    final w = quoted();
    final a = noise()..baseline[ex.eq] = 9000; // far over: sells
    for (var i = 0; i < 5; i++) {
      final before = held(w);
      stepAgent(w, a);
      expect(held(w), lessThan(before));
    }
    final b = noise()..baseline[ex.eq] = held(w) + 1000; // under: buys
    for (var i = 0; i < 5; i++) {
      final before = held(w);
      stepAgent(w, b);
      expect(held(w), greaterThan(before));
    }
  });

  test('stays near its start over many trades', () {
    final w = quoted();
    final a = noise();
    for (var i = 0; i < 400; i++) {
      stepAgent(w, a);
    }
    expect((held(w) - 10000).abs(), lessThan(115));
  });

  test('no order when the dice say no, halted, or margin-called', () {
    final w = quoted();
    stepAgent(w, noise(p: 0));
    expect(held(w), 10000);
    w.instruments[ex.eq]!.halted = true;
    stepAgent(w, noise());
    expect(held(w), 10000);
    w.instruments[ex.eq]!.halted = false;
    w.accounts['ACC:A']!.status = 'LIQUIDATING';
    final a = noise();
    stepAgent(w, a);
    expect(held(w), 10000);
    expect(a.baseline, isEmpty);
  });
}
