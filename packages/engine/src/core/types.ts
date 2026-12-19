/**
 * Canonical world-state model.
 *
 * INVARIANT: everything reachable from `WorldState` is plain JSON data (no class
 * instances, Maps, functions or cycles). That is what makes snapshot save/load
 * trivial and lets us prove determinism by hashing the serialized state.
 *
 * Split across ./types/* for size; import from here.
 */
export * from './types/market';
export * from './types/entities';
export * from './types/world';
