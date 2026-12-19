import type {
  Account,
  AccountStats,
  Company,
  Economy,
  Entity,
  Id,
  Instrument,
  MarginTerms,
  SimEvent,
  SimEventType,
  WorldState,
} from './types';

export class EngineError extends Error {
  constructor(
    public readonly code: string,
    message: string,
  ) {
    super(message);
    this.name = 'EngineError';
  }
}

export function nextSeq(w: WorldState): number {
  w.seq += 1;
  return w.seq;
}

export function newId(w: WorldState, prefix: string): Id {
  return `${prefix}-${nextSeq(w)}`;
}

export function emit(
  w: WorldState,
  type: SimEventType,
  headline: string,
  data: SimEvent['data'] = {},
  severity: SimEvent['severity'] = 'info',
): SimEvent {
  const ev: SimEvent = { seq: nextSeq(w), tick: w.tick, type, severity, headline, data };
  w.events.push(ev);
  if (w.events.length > w.config.maxEvents) w.events.splice(0, w.events.length - w.config.maxEvents);
  return ev;
}

export function getAccount(w: WorldState, id: Id): Account {
  const a = w.accounts[id];
  if (!a) throw new EngineError('NO_ACCOUNT', `Unknown account ${id}`);
  return a;
}

export function getInstrument(w: WorldState, id: Id): Instrument {
  const i = w.instruments[id];
  if (!i) throw new EngineError('NO_INSTRUMENT', `Unknown instrument ${id}`);
  return i;
}

export function getCompany(w: WorldState, id: Id): Company {
  const c = w.companies[id];
  if (!c) throw new EngineError('NO_COMPANY', `Unknown company ${id}`);
  return c;
}

export function getEconomy(w: WorldState, id: Id): Economy {
  const e = w.economies[id];
  if (!e) throw new EngineError('NO_ECONOMY', `Unknown economy ${id}`);
  return e;
}

export function getEntity(w: WorldState, id: Id): Entity {
  const e = w.entities[id];
  if (!e) throw new EngineError('NO_ENTITY', `Unknown entity ${id}`);
  return e;
}

export function numeraireEconomy(w: WorldState): Economy {
  for (const e of Object.values(w.economies)) if (e.isNumeraire) return e;
  throw new EngineError('NO_NUMERAIRE', 'World has no numeraire economy');
}

export function entityOfAccount(w: WorldState, accountId: Id): Entity | undefined {
  const acct = w.accounts[accountId];
  return acct ? w.entities[acct.ownerId] : undefined;
}

export function companyOfAccount(w: WorldState, accountId: Id): Company | undefined {
  const ent = entityOfAccount(w, accountId);
  return ent?.companyId ? w.companies[ent.companyId] : undefined;
}

export function emptyStats(): AccountStats {
  return {
    marginCalls: 0,
    forcedLiquidationQty: 0,
    forcedLiquidationNotional: 0,
    borrowFeesPaid: 0,
    interestPaid: 0,
    interestEarned: 0,
    taxesPaid: 0,
    dividendsReceived: 0,
    realizedGainsYtd: 0,
    deliveryPenaltiesPaid: 0,
    storageFeesPaid: 0,
    cdsPayoutsReceived: 0,
    peakEquity: 0,
  };
}

export function cashMargin(): MarginTerms {
  return {
    enabled: false,
    initialRatio: 1,
    maintenanceRatio: 0,
    creditSpread: 0.03,
    borrowSpread: 0.01,
    lenderBankCompanyId: null,
  };
}

export function createAccount(
  w: WorldState,
  opts: { id: Id; ownerId: Id; name: string; economyId: Id; cash: number; margin?: Partial<MarginTerms>; unlimited?: boolean },
): Account {
  if (w.accounts[opts.id]) throw new EngineError('DUP_ACCOUNT', `Account ${opts.id} exists`);
  const acct: Account = {
    id: opts.id,
    ownerId: opts.ownerId,
    name: opts.name,
    economyId: opts.economyId,
    cash: opts.cash,
    positions: {},
    options: {},
    storage: {},
    properties: {},
    margin: { ...cashMargin(), ...(opts.margin ?? {}) },
    status: 'ACTIVE',
    unlimited: opts.unlimited ?? false,
    stats: emptyStats(),
  };
  w.accounts[acct.id] = acct;
  return acct;
}

export function positionQty(acct: Account, instrumentId: Id): number {
  return acct.positions[instrumentId]?.qty ?? 0;
}
