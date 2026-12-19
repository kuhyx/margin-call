/// <reference lib="webworker" />
import { createSim } from '../simController';
import type { ToWorker } from '../protocol';

const sim = createSim((m) => self.postMessage(m), { setInterval: (f, ms) => self.setInterval(f, ms), clearInterval: (h) => self.clearInterval(h) });
self.onmessage = (ev: MessageEvent<ToWorker>) => sim.handle(ev.data);
