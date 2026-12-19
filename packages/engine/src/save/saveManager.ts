/**
 * Snapshot SaveManager. WorldState is plain JSON, so a save is the serialized
 * state plus a version and an FNV-1a checksum. Loading restores the exact RNG
 * stream, so a resumed game replays bit-identically.
 */
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync, unlinkSync } from 'node:fs';
import { join } from 'node:path';
import { fnv1a } from '../core/math';
import type { WorldState } from '../core/types';
import { EngineError } from '../core/world';

export const SAVE_FORMAT_VERSION = 1;

export interface SaveFile {
  format: 'margin-call-save';
  version: number;
  scenarioId: string;
  scenarioName: string;
  tick: number;
  savedAt: string;
  label: string;
  checksum: string;
  state: string;
}

export interface SaveSummary {
  slot: string;
  label: string;
  scenarioName: string;
  tick: number;
  savedAt: string;
}

export interface SaveStorage {
  write(slot: string, data: string): void;
  read(slot: string): string | null;
  list(): string[];
  remove(slot: string): void;
}

export class MemoryStorage implements SaveStorage {
  private slots = new Map<string, string>();
  write(slot: string, data: string): void {
    this.slots.set(slot, data);
  }
  read(slot: string): string | null {
    return this.slots.get(slot) ?? null;
  }
  list(): string[] {
    return [...this.slots.keys()].sort();
  }
  remove(slot: string): void {
    this.slots.delete(slot);
  }
}

export class FileStorage implements SaveStorage {
  constructor(private readonly dir: string) {
    mkdirSync(dir, { recursive: true });
  }
  private path(slot: string): string {
    if (!/^[\w.-]+$/.test(slot)) throw new EngineError('BAD_SLOT', `Invalid save slot name: ${slot}`);
    return join(this.dir, `${slot}.mcsave.json`);
  }
  write(slot: string, data: string): void {
    writeFileSync(this.path(slot), data, 'utf8');
  }
  read(slot: string): string | null {
    const p = this.path(slot);
    return existsSync(p) ? readFileSync(p, 'utf8') : null;
  }
  list(): string[] {
    return readdirSync(this.dir)
      .filter((f) => f.endsWith('.mcsave.json'))
      .map((f) => f.slice(0, -'.mcsave.json'.length))
      .sort();
  }
  remove(slot: string): void {
    const p = this.path(slot);
    if (existsSync(p)) unlinkSync(p);
  }
}

/** Serialize a world to a save string (pure; no storage). */
export function serializeWorld(w: WorldState, label = ''): string {
  const state = JSON.stringify(w);
  const file: SaveFile = {
    format: 'margin-call-save',
    version: SAVE_FORMAT_VERSION,
    scenarioId: w.scenarioId,
    scenarioName: w.scenarioName,
    tick: w.tick,
    savedAt: new Date().toISOString(),
    label,
    checksum: fnv1a(state),
    state,
  };
  return JSON.stringify(file);
}

export function deserializeWorld(data: string): WorldState {
  let file: SaveFile;
  try {
    file = JSON.parse(data) as SaveFile;
  } catch {
    throw new EngineError('CORRUPT_SAVE', 'Save file is not valid JSON');
  }
  if (file.format !== 'margin-call-save') throw new EngineError('BAD_FORMAT', 'Not a margin-call save');
  if (file.version !== SAVE_FORMAT_VERSION) throw new EngineError('BAD_VERSION', `Unsupported save version ${file.version}`);
  if (fnv1a(file.state) !== file.checksum) throw new EngineError('BAD_CHECKSUM', 'Save checksum mismatch (file corrupted or edited)');
  return JSON.parse(file.state) as WorldState;
}

/** Hash of the full world state, used for determinism checks. */
export function worldHash(w: WorldState): string {
  return fnv1a(JSON.stringify(w));
}

export class SaveManager {
  constructor(private readonly storage: SaveStorage = new MemoryStorage()) {}

  save(w: WorldState, slot: string, label = ''): SaveSummary {
    const data = serializeWorld(w, label);
    this.storage.write(slot, data);
    return { slot, label, scenarioName: w.scenarioName, tick: w.tick, savedAt: new Date().toISOString() };
  }

  load(slot: string): WorldState {
    const data = this.storage.read(slot);
    if (data === null) throw new EngineError('NO_SAVE', `No save in slot ${slot}`);
    return deserializeWorld(data);
  }

  list(): SaveSummary[] {
    const out: SaveSummary[] = [];
    for (const slot of this.storage.list()) {
      const data = this.storage.read(slot);
      if (!data) continue;
      try {
        const f = JSON.parse(data) as SaveFile;
        out.push({ slot, label: f.label, scenarioName: f.scenarioName, tick: f.tick, savedAt: f.savedAt });
      } catch {
        /* skip unreadable */
      }
    }
    return out;
  }

  remove(slot: string): void {
    this.storage.remove(slot);
  }
}
