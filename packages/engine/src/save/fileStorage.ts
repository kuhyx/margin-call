/** Disk-backed SaveStorage for Node (CLI, tests). Kept apart so browser bundles never pull in node:fs. */
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync, unlinkSync } from 'node:fs';
import { join } from 'node:path';
import { EngineError } from '../core/world';
import type { SaveStorage } from './saveManager';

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
