import { fdCos, fdLog } from './fdmath';
/**
 * Deterministic, serializable PRNG (sfc32). The full state lives inside the
 * world snapshot so a saved game resumes the exact same random stream.
 */
export interface RngState {
  a: number;
  b: number;
  c: number;
  d: number;
}

export function seedRng(seed: number): RngState {
  // splitmix32 to spread a small integer seed over the 128-bit state
  let s = seed >>> 0;
  const next = (): number => {
    s = (s + 0x9e3779b9) >>> 0;
    let z = s;
    z = Math.imul(z ^ (z >>> 16), 0x85ebca6b) >>> 0;
    z = Math.imul(z ^ (z >>> 13), 0xc2b2ae35) >>> 0;
    return (z ^ (z >>> 16)) >>> 0;
  };
  const st: RngState = { a: next(), b: next(), c: next(), d: next() };
  for (let i = 0; i < 12; i++) nextUint32(st);
  return st;
}

export function nextUint32(st: RngState): number {
  const t = (((st.a + st.b) >>> 0) + st.d) >>> 0;
  st.d = (st.d + 1) >>> 0;
  st.a = st.b ^ (st.b >>> 9);
  st.b = (st.c + (st.c << 3)) >>> 0;
  st.c = ((st.c << 21) | (st.c >>> 11)) >>> 0;
  st.c = (st.c + t) >>> 0;
  return t;
}

/** Uniform in [0, 1). */
export function rand(st: RngState): number {
  return nextUint32(st) / 4294967296;
}

export function randRange(st: RngState, lo: number, hi: number): number {
  return lo + (hi - lo) * rand(st);
}

export function randInt(st: RngState, lo: number, hiInclusive: number): number {
  return lo + Math.floor(rand(st) * (hiInclusive - lo + 1));
}

/** Standard normal via Box-Muller (consumes two uniforms). */
export function randNormal(st: RngState): number {
  const u = Math.max(rand(st), 1e-12);
  const v = rand(st);
  return Math.sqrt(-2 * fdLog(u)) * fdCos(2 * Math.PI * v);
}

export function shuffleInPlace<T>(st: RngState, arr: T[]): T[] {
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(rand(st) * (i + 1));
    const tmp = arr[i] as T;
    arr[i] = arr[j] as T;
    arr[j] = tmp;
  }
  return arr;
}
