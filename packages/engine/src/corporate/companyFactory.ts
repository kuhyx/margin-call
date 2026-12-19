/** Low-level company factory used by scenarios and INCORPORATE. */
import type { Company, EquityInstrument, Id, Jurisdiction, WorldState } from '../core/types';
import { EngineError, createAccount } from '../core/world';
import { createBook } from '../market/orderbook';
import { emptyAccruals } from './accounting';

export interface CompanyRecordOpts {
  id: Id;
  name: string;
  ticker: string;
  kind: Company['kind'];
  jurisdiction: Jurisdiction;
  economyId: Id;
  shares: number;
  cash: number;
  listed: boolean;
  createdByPlayer?: boolean;
  floatShares?: number;
  referencePrice?: number;
  maxShortInterest?: number;
  borrowSpread?: number;
  tickSize?: number;
}

/** Low-level: create company + entity + account + equity instrument (+ book if listed). */
export function createCompanyRecord(w: WorldState, o: CompanyRecordOpts): Company {
  const entityId = `ENT:${o.id}`;
  const accountId = `ACC:${o.id}`;
  const equityId = `EQ:${o.ticker}`;
  if (w.instruments[equityId]) throw new EngineError('DUP_TICKER', `Ticker ${o.ticker} exists`);
  w.entities[entityId] = { id: entityId, kind: 'COMPANY', name: o.name, accountId, jurisdiction: o.jurisdiction, companyId: o.id };
  createAccount(w, { id: accountId, ownerId: entityId, name: o.name, economyId: o.economyId, cash: o.cash });
  const eq: EquityInstrument = {
    id: equityId,
    kind: 'EQUITY',
    symbol: o.ticker,
    name: o.name,
    economyId: o.economyId,
    tickSize: o.tickSize ?? 0.01,
    multiplier: 1,
    listed: o.listed,
    shortable: o.listed,
    borrowSpread: o.borrowSpread ?? 0.005,
    maxShortInterest: o.maxShortInterest ?? 0.5,
    shortInterest: 0,
    referencePrice: o.referencePrice ?? 1,
    halted: false,
    delisted: false,
    companyId: o.id,
    sharesOutstanding: o.shares,
    floatShares: o.floatShares ?? o.shares,
  };
  w.instruments[equityId] = eq;
  if (o.listed) w.books[equityId] = createBook(equityId);
  const c: Company = {
    id: o.id,
    name: o.name,
    ticker: o.ticker,
    kind: o.kind,
    jurisdiction: o.jurisdiction,
    economyId: o.economyId,
    accountId,
    equityId,
    preferredId: null,
    sharesOutstanding: o.shares,
    operatingAssets: 0,
    revenueRunRate: 0,
    ebitdaMargin: 0,
    revenueGrowth: 0,
    gdpBeta: 0,
    depreciationRate: 0,
    dividendPerShare: 0,
    taxLossCarryforward: 0,
    retainedEarnings: 0,
    accruals: emptyAccruals(),
    statements: [],
    rating: 'BBB',
    ratingHistory: [],
    status: 'ACTIVE',
    bank: null,
    publicFloatAccountId: null,
    tenderPremiumRange: [0.15, 0.6],
    covenantBreaches: 0,
    createdByPlayer: o.createdByPlayer ?? false,
  };
  w.companies[c.id] = c;
  return c;
}
