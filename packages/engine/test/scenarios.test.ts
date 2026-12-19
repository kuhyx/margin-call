import { describe, expect, it } from 'vitest';
import { SCENARIOS, getScenario } from '../src/scenarios/registry';
import { crisisReached } from '../src/scenarios/schema';
import { run } from '../src/sim/engine';
import { deserializeWorld, serializeWorld, worldHash, SaveManager } from '../src/save/saveManager';

describe('historical crisis presets', () => {
  it('registry contains the five presets', () => {
    expect(SCENARIOS.map((s) => s.id).sort()).toEqual(
      ['black-wednesday-1992', 'crash-1929', 'gamma-squeeze-2021', 'negative-oil-2020', 'subprime-2008'].sort(),
    );
    expect(getScenario('crash-1929')?.year).toBe(1929);
  });

  for (const def of SCENARIOS) {
    it(`${def.id}: crisis mechanics fire`, () => {
      const w = def.build();
      run(w, def.durationTicks);
      const reached = crisisReached(w, def);
      for (const o of def.objectives) expect.soft(reached[o.id], `${def.id} ${o.id} (${o.counter}=${w.counters[o.counter]})`).toBe(true);
      // Prices must stay finite everywhere.
      for (const b of Object.values(w.books)) if (b.lastPrice !== null) expect(Number.isFinite(b.lastPrice)).toBe(true);
    });
  }
});

describe('determinism', () => {
  for (const def of SCENARIOS) {
    it(`${def.id}: same seed => identical world; save/load mid-run is seamless`, () => {
      const n = Math.min(def.durationTicks, 200);
      const half = Math.floor(n / 2);

      const a = def.build(7);
      run(a, n);
      const b = def.build(7);
      run(b, n);
      expect(worldHash(a)).toBe(worldHash(b));

      const c = def.build(7);
      run(c, half);
      const mgr = new SaveManager();
      mgr.save(c, 'slot1', 'mid');
      const restored = mgr.load('slot1');
      run(restored, n - half);
      expect(restored.counters).toEqual(a.counters);
      expect(worldHash(restored)).toBe(worldHash(a));
    });
  }

  it('rejects a tampered save', () => {
    const w = SCENARIOS[0]!.build();
    const s = serializeWorld(w);
    const f = JSON.parse(s);
    f.state = f.state.replace('"tick":0', '"tick":1');
    expect(() => deserializeWorld(JSON.stringify(f))).toThrow();
  });
});
