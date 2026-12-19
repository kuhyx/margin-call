/**
 * Determinism fixtures for the Dart port (app/test/engine/determinism_test.dart).
 *
 *   tsx scripts/export-trace.ts                  write app/test/fixtures/<scenario>.jsonl
 *   tsx scripts/export-trace.ts <id> <tick>      print the canonical state after <tick> ticks
 *
 * Each fixture: line 1 = the scenario's initial world (default seed), then one
 * line per tick: [tick, fnv1a(canonical JSON of the world)]. Canonical JSON sorts
 * object keys, so field order does not matter, only values.
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SCENARIOS, getScenario } from '../src/scenarios/registry';
import { step } from '../src/sim/engine';
import { fnv1a } from '../src/core/math';

export function canonical(v: unknown): string {
  if (v === null || typeof v !== 'object') return JSON.stringify(v) ?? 'null';
  if (Array.isArray(v)) return `[${v.map(canonical).join(',')}]`;
  const o = v as Record<string, unknown>;
  const keys = Object.keys(o).filter((k) => o[k] !== undefined).sort();
  return `{${keys.map((k) => `${JSON.stringify(k)}:${canonical(o[k])}`).join(',')}}`;
}

const [id, tickArg] = process.argv.slice(2);
if (id) {
  const def = getScenario(id);
  if (!def) throw new Error(`unknown scenario ${id}`);
  const w = def.build();
  for (let i = 0; i < Number(tickArg ?? 0); i++) step(w);
  process.stdout.write(canonical(w) + '\n');
} else {
  const out = join(dirname(fileURLToPath(import.meta.url)), '../../../app/test/fixtures');
  mkdirSync(out, { recursive: true });
  for (const def of SCENARIOS) {
    const w = def.build();
    const lines = [JSON.stringify(w)];
    while (w.tick < w.durationTicks) {
      step(w);
      lines.push(JSON.stringify([w.tick, fnv1a(canonical(w))]));
    }
    writeFileSync(join(out, `${def.id}.jsonl`), lines.join('\n') + '\n');
    console.log(def.id, lines.length - 1, 'ticks');
  }
}
