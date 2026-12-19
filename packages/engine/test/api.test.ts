import { describe, expect, it } from 'vitest';
import * as engine from '../src/index';

describe('public API barrel', () => {
  it('drives a scenario end to end through the barrel', () => {
    const def = engine.getScenario('gamma-squeeze-2021')!;
    const w = def.build();
    engine.run(w, 16);
    expect(w.tick).toBe(16);
    const mgr = new engine.SaveManager();
    mgr.save(w, 'a');
    expect(engine.worldHash(mgr.load('a'))).toBe(engine.worldHash(w));
    expect(typeof engine.dispatch).toBe('function');
    expect(typeof engine.blackScholes).toBe('function');
  });
});
