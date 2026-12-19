/**
 * Simulation controller: owns the WorldState and the play loop. Pure of DOM so
 * it runs in the worker and in tests.
 */
import { deserializeWorld, dispatch, getScenario, serializeWorld, step, type WorldState } from '@margin-call/engine';
import type { FromWorker, ToWorker } from './protocol';
import { makeSnapshot } from './snapshot';

export interface Timers {
  setInterval(f: () => void, ms: number): number;
  clearInterval(h: number): void;
}

const FRAME_MS = 100;

export function createSim(post: (m: FromWorker) => void, timers: Timers) {
  let w: WorldState | null = null;
  let selected: string | null = null;
  let running = false;
  let tps = 8;
  let handle: number | null = null;
  let carry = 0;

  const publish = () => {
    if (w) post({ type: 'SNAPSHOT', snapshot: makeSnapshot(w, selected), running, ticksPerSecond: tps });
  };
  const advance = (n: number) => {
    if (!w) return;
    for (let i = 0; i < n && w.tick < w.durationTicks; i++) step(w);
    if (w.tick >= w.durationTicks) stop();
  };
  const stop = () => {
    running = false;
    if (handle !== null) timers.clearInterval(handle);
    handle = null;
  };
  const start = () => {
    if (running || !w) return;
    running = true;
    handle = timers.setInterval(() => {
      carry += (tps * FRAME_MS) / 1000;
      const n = Math.floor(carry);
      carry -= n;
      if (n > 0) {
        advance(n);
        publish();
      }
    }, FRAME_MS);
  };

  function handle_(m: ToWorker): void {
    try {
      switch (m.type) {
        case 'LOAD_SCENARIO': {
          const def = getScenario(m.scenarioId);
          if (!def) throw new Error(`Unknown scenario ${m.scenarioId}`);
          stop();
          w = def.build(m.seed);
          selected = null;
          break;
        }
        case 'PLAY':
          start();
          break;
        case 'PAUSE':
          stop();
          break;
        case 'SPEED':
          tps = Math.max(1, Math.min(240, m.ticksPerSecond));
          break;
        case 'STEP':
          advance(m.ticks);
          break;
        case 'SELECT':
          selected = m.instrumentId;
          break;
        case 'DISPATCH': {
          if (!w) throw new Error('No game loaded');
          const r = dispatch(w, m.command);
          post({ type: 'RESULT', requestId: m.requestId, ok: r.ok, message: r.ok ? 'Done' : r.error });
          break;
        }
        case 'SAVE':
          if (!w) throw new Error('No game loaded');
          post({ type: 'SAVE_DATA', slot: m.slot, data: serializeWorld(w, m.label ?? '') });
          break;
        case 'LOAD':
          stop();
          w = deserializeWorld(m.data);
          selected = null;
          break;
      }
    } catch (e) {
      post({ type: 'ERROR', message: e instanceof Error ? e.message : String(e) });
    }
    publish();
  }

  return { handle: handle_, world: () => w };
}
