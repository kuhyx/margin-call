/** Headless scenario runner: `npm run sim -- <scenarioId> [ticks] [seed]`. */
import { getScenario, SCENARIOS } from '../src/scenarios/registry';
import { crisisReached } from '../src/scenarios/schema';
import { run } from '../src/sim/engine';
import { markPrice } from '../src/market/pricing';

const [id = 'crash-1929', ticksArg, seedArg] = process.argv.slice(2);
const def = getScenario(id);
if (!def) {
  console.error(`Unknown scenario ${id}. Available: ${SCENARIOS.map((s) => s.id).join(', ')}`);
  process.exit(1);
}
const w = def.build(seedArg ? Number(seedArg) : undefined);
const ticks = ticksArg ? Number(ticksArg) : def.durationTicks;
const watch = Object.values(w.instruments).filter((i) => i.listed).map((i) => i.id).slice(0, 6);
const t0 = performance.now();
run(w, ticks, (s) => {
  if (s.tick % 40 === 0) {
    const px = watch.map((i) => `${s.instruments[i]!.symbol}=${markPrice(s, i).toFixed(4)}`).join(' ');
    const econ = Object.values(s.economies).map((e) => `${e.id}:r=${(e.baseRate * 100).toFixed(2)}% gap=${(e.outputGap * 100).toFixed(1)}%`).join(' ');
    console.log(`t=${s.tick} ${px} | ${econ}`);
  }
});
console.log(`\n${def.name}: ${w.tick} ticks in ${(performance.now() - t0).toFixed(0)}ms`);
console.log('counters', JSON.stringify(w.counters));
console.log('objectives', JSON.stringify(crisisReached(w, def)));
const crit = w.events.filter((e) => e.severity === 'critical' || e.type === 'SCENARIO');
for (const e of crit.slice(0, 25)) console.log(`  [${e.tick}] ${e.type}: ${e.headline}`);
if (crit.length > 25) console.log(`  ... ${crit.length - 25} more critical events`);
