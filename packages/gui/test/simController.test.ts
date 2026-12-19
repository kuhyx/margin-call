import { describe, expect, it } from 'vitest';
import { createSim } from '../src/simController';
import type { FromWorker } from '../src/protocol';

const noTimers = { setInterval: () => 0, clearInterval: () => undefined };

function harness() {
  const out: FromWorker[] = [];
  const sim = createSim((m) => out.push(m), noTimers);
  const last = () => [...out].reverse().find((m) => m.type === 'SNAPSHOT') as Extract<FromWorker, { type: 'SNAPSHOT' }>;
  return { sim, out, last };
}

describe('sim controller', () => {
  it('loads a scenario, steps, and snapshots', () => {
    const { sim, last } = harness();
    sim.handle({ type: 'LOAD_SCENARIO', scenarioId: 'crash-1929' });
    expect(last().snapshot.tick).toBe(0);
    expect(last().snapshot.instruments.length).toBeGreaterThan(0);
    sim.handle({ type: 'STEP', ticks: 16 });
    const s = last().snapshot;
    expect(s.tick).toBe(16);
    expect(s.depth).not.toBeNull();
    expect(s.objectives.length).toBe(3);
    expect(JSON.parse(JSON.stringify(s))).toEqual(s);
  });

  it('dispatches a player order and reports the result', () => {
    const { sim, out, last } = harness();
    sim.handle({ type: 'LOAD_SCENARIO', scenarioId: 'crash-1929' });
    sim.handle({ type: 'STEP', ticks: 8 });
    const inst = last().snapshot.instruments.find((i) => i.id === 'EQ:RCA')!;
    sim.handle({ type: 'DISPATCH', requestId: 1, command: { type: 'ORDER', order: { type: 'MARKET', instrumentId: inst.id, side: 'BUY', qty: 10 } } });
    const r = out.find((m) => m.type === 'RESULT') as Extract<FromWorker, { type: 'RESULT' }>;
    expect(r.ok).toBe(true);
    expect(last().snapshot.positions.some((p) => p.id === inst.id)).toBe(true);
  });

  it('round-trips a save', () => {
    const { sim, out, last } = harness();
    sim.handle({ type: 'LOAD_SCENARIO', scenarioId: 'gamma-squeeze-2021' });
    sim.handle({ type: 'STEP', ticks: 20 });
    sim.handle({ type: 'SAVE', slot: 'a' });
    const data = (out.find((m) => m.type === 'SAVE_DATA') as Extract<FromWorker, { type: 'SAVE_DATA' }>).data;
    sim.handle({ type: 'STEP', ticks: 20 });
    sim.handle({ type: 'LOAD', data });
    expect(last().snapshot.tick).toBe(20);
  });

  it('reports errors instead of throwing', () => {
    const { sim, out } = harness();
    sim.handle({ type: 'LOAD_SCENARIO', scenarioId: 'nope' });
    expect(out.some((m) => m.type === 'ERROR')).toBe(true);
  });
});
