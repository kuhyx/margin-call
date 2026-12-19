/** Save slots kept in the browser's localStorage (the worker cannot reach it). */
const PREFIX = 'margin-call:save:';

export interface SaveSlot {
  slot: string;
  savedAt: string;
  size: number;
}

export function listSaves(store: Storage = localStorage): SaveSlot[] {
  const out: SaveSlot[] = [];
  for (let i = 0; i < store.length; i++) {
    const k = store.key(i);
    if (!k?.startsWith(PREFIX)) continue;
    const raw = store.getItem(k) ?? '';
    const meta = store.getItem(`${k}:meta`);
    if (k.endsWith(':meta')) continue;
    out.push({ slot: k.slice(PREFIX.length), savedAt: meta ?? '', size: raw.length });
  }
  return out.sort((a, b) => b.savedAt.localeCompare(a.savedAt));
}

export function writeSave(slot: string, data: string, store: Storage = localStorage): void {
  store.setItem(PREFIX + slot, data);
  store.setItem(`${PREFIX}${slot}:meta`, new Date().toISOString());
}

export function readSave(slot: string, store: Storage = localStorage): string | null {
  return store.getItem(PREFIX + slot);
}

export function removeSave(slot: string, store: Storage = localStorage): void {
  store.removeItem(PREFIX + slot);
  store.removeItem(`${PREFIX}${slot}:meta`);
}
