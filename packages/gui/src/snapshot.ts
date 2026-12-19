/** Compact, serializable view of the world sent from the sim worker to the UI. */
import {
  balanceSheet,
  controls,
  stakeFraction,
  crisisReached,
  formatDate,
  getScenario,
  l2Depth,
  markPrice,
  quoteOption,
  type L2Depth,
  type WorldState,
} from '@margin-call/engine';

export interface InstrumentRow {
  id: string;
  symbol: string;
  name: string;
  kind: string;
  price: number;
  change: number;
  held: number;
}

export interface Snapshot {
  scenarioId: string;
  scenarioName: string;
  tick: number;
  date: string;
  duration: number;
  instruments: InstrumentRow[];
  selected: string | null;
  depth: L2Depth | null;
  candles: { tick: number; close: number; high: number; low: number }[];
  player: { cash: number; equity: number; totalAssets: number; totalDebt: number; marginRatio: number; status: string };
  positions: { id: string; symbol: string; qty: number; avgCost: number; price: number; pnl: number }[];
  events: { seq: number; tick: number; date: string; severity: string; type: string; headline: string }[];
  economies: { id: string; name: string; currency: string; baseRate: number; inflation: number; outputGap: number }[];
  companies: { id: string; name: string; ticker: string; kind: string; status: string; price: number; controlled: boolean; stake: number; cash: number; dps: number; shares: number }[];
  objectives: { id: string; description: string; reached: boolean }[];
  counters: Record<string, number>;
  options: { id: string; underlyingId: string; type: string; strike: number; expiryTick: number; bid: number; ask: number; iv: number; delta: number; held: number }[];
  loans: { id: string; principal: number; rate: number }[];
  lenders: { accountId: string; name: string }[];
  maxTicks: number;
  optionables: { id: string; symbol: string; price: number }[];
}

export function playerAccountId(w: WorldState): string {
  return w.entities[w.playerEntityId]!.accountId;
}

export function makeSnapshot(w: WorldState, selected: string | null): Snapshot {
  const acct = w.accounts[playerAccountId(w)]!;
  const bs = balanceSheet(w, acct);
  const instruments: InstrumentRow[] = Object.values(w.instruments)
    .filter((i) => i.listed && !i.delisted)
    .map((i) => {
      const price = markPrice(w, i.id);
      const c = w.candles[i.id];
      const first = c && c.length > 0 ? c[Math.max(0, c.length - 8)]!.open : price;
      return { id: i.id, symbol: i.symbol, name: i.name, kind: i.kind, price, change: first ? price / first - 1 : 0, held: acct.positions[i.id]?.qty ?? 0 };
    });
  const sel = selected && w.instruments[selected] ? selected : (instruments[0]?.id ?? null);
  const book = sel ? w.books[sel] : undefined;
  const def = getScenario(w.scenarioId);
  const reached = def ? crisisReached(w, def) : {};
  return {
    scenarioId: w.scenarioId,
    scenarioName: w.scenarioName,
    tick: w.tick,
    date: formatDate(w.tick, w.startYear),
    duration: w.durationTicks,
    instruments,
    selected: sel,
    depth: book ? l2Depth(book, 10) : null,
    candles: (sel ? (w.candles[sel] ?? []) : []).slice(-240).map((c) => ({ tick: c.tick, close: c.close, high: c.high, low: c.low })),
    player: { cash: acct.cash, equity: bs.equity, totalAssets: bs.totalAssets, totalDebt: bs.totalDebt, marginRatio: bs.marginRatio, status: acct.status },
    positions: Object.entries(acct.positions)
      .filter(([, p]) => Math.abs(p.qty) > 1e-9)
      .map(([id, p]) => {
        const inst = w.instruments[id];
        const price = inst ? markPrice(w, id) : 0;
        const mult = inst?.multiplier ?? 1;
        return { id, symbol: inst?.symbol ?? id, qty: p.qty, avgCost: p.avgCost, price, pnl: (price - p.avgCost) * p.qty * mult };
      }),
    events: w.events.slice(-60).reverse().map((e) => ({ seq: e.seq, tick: e.tick, date: formatDate(e.tick, w.startYear), severity: e.severity, type: e.type, headline: e.headline })),
    economies: Object.values(w.economies).map((e) => ({ id: e.id, name: e.name, currency: e.currency, baseRate: e.baseRate, inflation: e.inflation, outputGap: e.outputGap })),
    companies: Object.values(w.companies).map((c) => ({
      id: c.id,
      name: c.name,
      ticker: c.ticker,
      kind: c.kind,
      status: c.status,
      price: w.instruments[c.equityId] ? markPrice(w, c.equityId) : 0,
      controlled: controls(w, w.playerEntityId, c.id),
      stake: stakeFraction(w, w.playerEntityId, c.id),
      cash: w.accounts[c.accountId]?.cash ?? 0,
      dps: c.dividendPerShare,
      shares: c.sharesOutstanding,
    })),
    objectives: (def?.objectives ?? []).map((o) => ({ id: o.id, description: o.description, reached: reached[o.id] ?? false })),
    counters: { ...w.counters },
    options: Object.values(w.options)
      .filter((o) => !o.expired)
      .map((o) => {
        const q = quoteOption(w, o);
        return { id: o.id, underlyingId: o.underlyingId, type: o.type, strike: o.strike, expiryTick: o.expiryTick, bid: q.bid, ask: q.ask, iv: q.iv, delta: q.greeks.delta, held: acct.options[o.id]?.qty ?? 0 };
      }),
    loans: Object.values(w.loans)
      .filter((l) => l.borrowerAccountId === acct.id && l.status === 'ACTIVE')
      .map((l) => ({ id: l.id, principal: l.principal, rate: l.rateType === 'FIXED' ? l.fixedRate : (w.economies[l.economyId]?.baseRate ?? 0) + l.spread })),
    lenders: Object.values(w.companies)
      .filter((c) => c.kind === 'BANK' && c.status === 'ACTIVE')
      .map((c) => ({ accountId: c.accountId, name: c.name })),
    maxTicks: w.durationTicks,
    optionables: [...new Set(w.agents.flatMap((a) => (a.kind === 'OptionsDeltaHedger' ? a.underlyingIds : [])))].map((id) => ({
      id,
      symbol: w.instruments[id]?.symbol ?? id,
      price: w.instruments[id] ? markPrice(w, id) : 0,
    })),
  };
}
