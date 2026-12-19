/** React hook that owns the sim worker and exposes the latest snapshot plus actions. */
import { useCallback, useEffect, useRef, useState } from 'react';
import type { Command } from '@margin-call/engine';
import type { FromWorker, ToWorker } from './protocol';
import type { Snapshot } from './snapshot';
import { writeSave } from './saves';

export interface Toast {
  id: number;
  ok: boolean;
  text: string;
}

export function useSim() {
  const worker = useRef<Worker | null>(null);
  const pending = useRef(new Map<number, string>());
  const nextId = useRef(1);
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null);
  const [running, setRunning] = useState(false);
  const [tps, setTps] = useState(8);
  const [toasts, setToasts] = useState<Toast[]>([]);
  const [savesVersion, setSavesVersion] = useState(0);

  const toast = useCallback((ok: boolean, text: string) => {
    const id = nextId.current++;
    setToasts((t) => [...t.slice(-4), { id, ok, text }]);
    setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), 4500);
  }, []);

  useEffect(() => {
    const wk = new Worker(new URL('./worker/sim.worker.ts', import.meta.url), { type: 'module' });
    worker.current = wk;
    wk.onmessage = (ev: MessageEvent<FromWorker>) => {
      const m = ev.data;
      switch (m.type) {
        case 'SNAPSHOT':
          setSnapshot(m.snapshot);
          setRunning(m.running);
          setTps(m.ticksPerSecond);
          break;
        case 'RESULT': {
          const label = pending.current.get(m.requestId) ?? 'Command';
          pending.current.delete(m.requestId);
          toast(m.ok, m.ok ? `${label}: ${m.message}` : `${label} failed: ${m.message}`);
          break;
        }
        case 'SAVE_DATA':
          try {
            writeSave(m.slot, m.data);
            setSavesVersion((v) => v + 1);
            toast(true, `Saved to slot "${m.slot}"`);
          } catch (e) {
            toast(false, `Save failed: ${e instanceof Error ? e.message : String(e)}`);
          }
          break;
        case 'ERROR':
          toast(false, m.message);
          break;
      }
    };
    return () => wk.terminate();
  }, [toast]);

  const send = useCallback((m: ToWorker) => worker.current?.postMessage(m), []);
  const run = useCallback(
    (command: Command, label: string = command.type) => {
      const requestId = nextId.current++;
      pending.current.set(requestId, label);
      send({ type: 'DISPATCH', command, requestId });
    },
    [send],
  );

  return { snapshot, running, tps, toasts, savesVersion, send, run, toast };
}

export type Sim = ReturnType<typeof useSim>;
