/**
 * Ownership DAG. Nodes are entities (player, companies, funds); edges are
 * common-equity stakes. Classification per edge:
 *   < 20%       PASSIVE        (fair value, dividends only)
 *   20 – 49.9%  EQUITY_METHOD  (share of investee net income)
 *   ≥ 50%       CONTROL        (consolidated; unlocks corporate actions)
 * Control is transitive: X controls C if X plus entities X controls hold ≥ 50%.
 */
import type { Company, Id, WorldState } from '../core/types';

export type StakeClass = 'PASSIVE' | 'EQUITY_METHOD' | 'CONTROL';

export interface OwnershipEdge {
  ownerEntityId: Id;
  companyId: Id;
  shares: number;
  fraction: number;
  classification: StakeClass;
}

export const classifyStake = (f: number): StakeClass => (f >= 0.5 ? 'CONTROL' : f >= 0.2 ? 'EQUITY_METHOD' : 'PASSIVE');

export function ownershipEdges(w: WorldState, minFraction = 0.005): OwnershipEdge[] {
  const edges: OwnershipEdge[] = [];
  for (const c of Object.values(w.companies)) {
    if (c.status === 'MERGED') continue;
    for (const acct of Object.values(w.accounts)) {
      const q = acct.positions[c.equityId]?.qty ?? 0;
      if (q <= 0) continue;
      if (acct.id === c.accountId) continue; // treasury stock
      const fraction = q / Math.max(1, c.sharesOutstanding);
      if (fraction < minFraction) continue;
      edges.push({ ownerEntityId: acct.ownerId, companyId: c.id, shares: q, fraction, classification: classifyStake(fraction) });
    }
  }
  return edges;
}

export function stakeFraction(w: WorldState, ownerEntityId: Id, companyId: Id): number {
  const c = w.companies[companyId];
  if (!c) return 0;
  let q = 0;
  for (const a of Object.values(w.accounts)) if (a.ownerId === ownerEntityId) q += Math.max(0, a.positions[c.equityId]?.qty ?? 0);
  return q / Math.max(1, c.sharesOutstanding);
}

/** Entity ids of every company controlled (directly or transitively) by `rootEntityId`. */
export function controlledCompanies(w: WorldState, rootEntityId: Id): Set<Id> {
  const controllers = new Set<Id>([rootEntityId]);
  const controlled = new Set<Id>();
  const edges = ownershipEdges(w, 0);
  let changed = true;
  while (changed) {
    changed = false;
    for (const c of Object.values(w.companies)) {
      if (controlled.has(c.id) || c.status !== 'ACTIVE') continue;
      let f = 0;
      for (const e of edges) if (e.companyId === c.id && controllers.has(e.ownerEntityId)) f += e.fraction;
      if (f >= 0.5 - 1e-9) {
        controlled.add(c.id);
        const ent = entityOfCompany(w, c);
        if (ent) controllers.add(ent);
        changed = true;
      }
    }
  }
  return controlled;
}

export function entityOfCompany(w: WorldState, c: Company): Id | undefined {
  return w.accounts[c.accountId]?.ownerId;
}

export function controls(w: WorldState, rootEntityId: Id, companyId: Id): boolean {
  return controlledCompanies(w, rootEntityId).has(companyId);
}

/** Does `actorEntityId` act for `entityId` (itself, or a company it controls)? */
export function actsFor(w: WorldState, actorEntityId: Id, entityId: Id): boolean {
  if (actorEntityId === entityId) return true;
  const ent = w.entities[entityId];
  return !!ent?.companyId && controls(w, actorEntityId, ent.companyId);
}

/** Look-through economic ownership of `companyId` by `rootEntityId` (product along all paths). */
export function lookThroughFraction(w: WorldState, rootEntityId: Id, companyId: Id, depth = 0): number {
  if (depth > 12) return 0;
  const edges = ownershipEdges(w, 0).filter((e) => e.companyId === companyId);
  let f = 0;
  for (const e of edges) {
    if (e.ownerEntityId === rootEntityId) f += e.fraction;
    else {
      const owner = w.entities[e.ownerEntityId];
      if (owner?.companyId) f += e.fraction * lookThroughFraction(w, rootEntityId, owner.companyId, depth + 1);
    }
  }
  return f;
}

export interface DagNode {
  id: Id;
  label: string;
  kind: string;
  jurisdiction: string;
  companyId: Id | null;
  controlledByPlayer: boolean;
  isPlayer: boolean;
  status: string;
}

export interface OwnershipGraph {
  nodes: DagNode[];
  edges: OwnershipEdge[];
}

export function ownershipGraph(w: WorldState, minFraction = 0.01): OwnershipGraph {
  const edges = ownershipEdges(w, minFraction);
  const controlled = controlledCompanies(w, w.playerEntityId);
  const ids = new Set<Id>();
  for (const e of edges) {
    ids.add(e.ownerEntityId);
    const c = w.companies[e.companyId];
    const ent = c ? entityOfCompany(w, c) : undefined;
    if (ent) ids.add(ent);
  }
  for (const c of Object.values(w.companies)) {
    const ent = entityOfCompany(w, c);
    if (ent) ids.add(ent);
  }
  ids.add(w.playerEntityId);
  const nodes: DagNode[] = [];
  for (const id of ids) {
    const ent = w.entities[id];
    if (!ent) continue;
    nodes.push({
      id,
      label: ent.name,
      kind: ent.kind,
      jurisdiction: ent.jurisdiction,
      companyId: ent.companyId,
      controlledByPlayer: !!ent.companyId && controlled.has(ent.companyId),
      isPlayer: id === w.playerEntityId,
      status: ent.companyId ? (w.companies[ent.companyId]?.status ?? 'ACTIVE') : 'ACTIVE',
    });
  }
  // Edges point owner-entity → company-entity for rendering.
  return {
    nodes,
    edges: edges.map((e) => ({ ...e })),
  };
}
