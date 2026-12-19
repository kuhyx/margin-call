import { describe, expect, it } from 'vitest';
import { taylorRate, loanRate } from '../src/macro/centralBank';
import { blackScholes } from '../src/instruments/blackScholes';
import { storageCostPerTick } from '../src/market/pricing';
import { addCompany, addEconomy, addEntity, emptyWorld, giveUnits } from '../src/scenarios/builder';
import { submitOrder } from '../src/market/exchange';
import { bestAsk, bestBid, l2Depth } from '../src/market/orderbook';
import { seedRng, rand } from '../src/core/rng';

describe('Taylor rule', () => {
  it('r = r_neutral + pi + 0.5(pi - pi*) + 0.5 gap', () => {
    const r = taylorRate({ neutralRate: 0.02, inflation: 0.04, targetInflation: 0.02, outputGap: -0.02 });
    expect(r).toBeCloseTo(0.02 + 0.04 + 0.5 * 0.02 + 0.5 * -0.02, 12);
  });
  it('loan rate = base + credit spread', () => {
    expect(loanRate(0.05, 0.03)).toBeCloseTo(0.08, 12);
  });
});

describe('Black-Scholes', () => {
  const S = 100, K = 95, T = 0.5, r = 0.04, sigma = 0.3;
  const call = blackScholes({ type: 'CALL', S, K, T, r, sigma });
  const put = blackScholes({ type: 'PUT', S, K, T, r, sigma });
  it('satisfies put-call parity', () => {
    expect(call.price - put.price).toBeCloseTo(S - K * Math.exp(-r * T), 6);
  });
  it('greeks are consistent', () => {
    expect(call.delta - put.delta).toBeCloseTo(1, 6);
    expect(call.gamma).toBeCloseTo(put.gamma, 9);
    expect(call.vega).toBeCloseTo(put.vega, 9);
    expect(call.delta).toBeGreaterThan(0.5);
    expect(call.gamma).toBeGreaterThan(0);
  });
  it('matches a finite-difference delta', () => {
    const h = 0.01;
    const up = blackScholes({ type: 'CALL', S: S + h, K, T, r, sigma }).price;
    const dn = blackScholes({ type: 'CALL', S: S - h, K, T, r, sigma }).price;
    expect((up - dn) / (2 * h)).toBeCloseTo(call.delta, 4);
  });
});

describe('storage cost', () => {
  it('C0 + k / (1-u)^2 and explodes near full', () => {
    expect(storageCostPerTick(0.01, 0.002, 0)).toBeCloseTo(0.012, 12);
    expect(storageCostPerTick(0.01, 0.002, 0.5)).toBeCloseTo(0.01 + 0.002 / 0.25, 12);
    expect(storageCostPerTick(0.01, 0.002, 0.99)).toBeGreaterThan(storageCostPerTick(0.01, 0.002, 0.9) * 50);
    expect(Number.isFinite(storageCostPerTick(0.01, 0.002, 1))).toBe(true);
  });
});

describe('seeded RNG', () => {
  it('is reproducible', () => {
    const a = seedRng(42), b = seedRng(42);
    const xs = Array.from({ length: 5 }, () => rand(a));
    const ys = Array.from({ length: 5 }, () => rand(b));
    expect(xs).toEqual(ys);
  });
});

function lobWorld() {
  const w = emptyWorld({ scenarioId: 't', scenarioName: 't', startYear: 2000, seed: 1, durationTicks: 10, numeraire: 'USD' });
  addEconomy(w, { id: 'US', name: 'US', currency: 'USD', isNumeraire: true });
  addCompany(w, { id: 'ACME', name: 'Acme', ticker: 'ACME', economyId: 'US', shares: 1_000_000, price: 10, cash: 1_000_000 });
  const mk = (id: string) => {
    const acc = addEntity(w, { id, kind: 'AGENT', name: id, economyId: 'US', cash: 1_000_000 });
    giveUnits(w, acc, 'EQ:ACME', 10_000, 10);
    return acc;
  };
  return { w, A: mk('A'), B: mk('B'), C: mk('C'), D: mk('D') };
}

describe('limit order book', () => {
  it('price-time priority with partial fills', () => {
    const { w, A, B, C } = lobWorld();
    submitOrder(w, { type: 'LIMIT', accountId: A, instrumentId: 'EQ:ACME', side: 'SELL', qty: 100, price: 10.1 });
    submitOrder(w, { type: 'LIMIT', accountId: B, instrumentId: 'EQ:ACME', side: 'SELL', qty: 100, price: 10.1 });
    submitOrder(w, { type: 'LIMIT', accountId: B, instrumentId: 'EQ:ACME', side: 'SELL', qty: 100, price: 10.0 });
    const res = submitOrder(w, { type: 'MARKET', accountId: C, instrumentId: 'EQ:ACME', side: 'BUY', qty: 150 });
    expect(res.filledQty).toBe(150);
    // best price first (B @ 10.0), then earliest at 10.1 (A)
    expect(res.fills.map((f) => f.price)).toEqual([10.0, 10.1]);
    const book = w.books['EQ:ACME']!;
    expect(bestAsk(book)).toBeCloseTo(10.1);
    const lvl = book.asks[0]!;
    expect(lvl.orders[0]!.accountId).toBe(A);
    expect(lvl.orders[0]!.qty).toBe(50);
    expect(lvl.orders[1]!.accountId).toBe(B);
  });

  it('limit order rests and L2 depth aggregates levels', () => {
    const { w, A, B } = lobWorld();
    const r1 = submitOrder(w, { type: 'LIMIT', accountId: A, instrumentId: 'EQ:ACME', side: 'BUY', qty: 100, price: 9.9 });
    submitOrder(w, { type: 'LIMIT', accountId: B, instrumentId: 'EQ:ACME', side: 'BUY', qty: 50, price: 9.9 });
    expect(r1.status).toBe('RESTING');
    const d = l2Depth(w.books['EQ:ACME']!);
    expect(d.bids[0]!.price).toBeCloseTo(9.9);
    expect(d.bids[0]!.qty).toBe(150);
    const c = submitOrder(w, { type: 'CANCEL', accountId: A, instrumentId: 'EQ:ACME', orderId: r1.orderId });
    expect(c.status).toBe('CANCELLED');
    expect(l2Depth(w.books['EQ:ACME']!).bids[0]!.qty).toBe(50);
  });

  it('iceberg shows only its clip and loses priority on refill', () => {
    const { w, A, B, C } = lobWorld();
    submitOrder(w, { type: 'ICEBERG', accountId: A, instrumentId: 'EQ:ACME', side: 'SELL', qty: 300, price: 10, displaySize: 100 });
    submitOrder(w, { type: 'LIMIT', accountId: B, instrumentId: 'EQ:ACME', side: 'SELL', qty: 100, price: 10 });
    expect(l2Depth(w.books['EQ:ACME']!).asks[0]!.qty).toBe(200);
    const r = submitOrder(w, { type: 'MARKET', accountId: C, instrumentId: 'EQ:ACME', side: 'BUY', qty: 150 });
    // first 100 from the iceberg clip, then B (iceberg refilled behind B)
    const lvl = w.books['EQ:ACME']!.asks[0]!;
    expect(lvl.orders[0]!.accountId).toBe(B);
    expect(lvl.orders[0]!.qty).toBe(50);
    expect(lvl.orders[1]!.accountId).toBe(A);
    expect(lvl.orders[1]!.qty).toBe(200);
  });

  it('stop-loss triggers into a market sell once last trades through', () => {
    const { w, A, B, C, D } = lobWorld();
    const s = submitOrder(w, { type: 'STOP_LOSS', accountId: D, instrumentId: 'EQ:ACME', side: 'SELL', qty: 100, stopPrice: 9.5 });
    expect(s.status).toBe('STOP_PENDING');
    submitOrder(w, { type: 'LIMIT', accountId: A, instrumentId: 'EQ:ACME', side: 'BUY', qty: 500, price: 9.4 });
    submitOrder(w, { type: 'MARKET', accountId: B, instrumentId: 'EQ:ACME', side: 'SELL', qty: 50 });
    void C;
    expect(w.books['EQ:ACME']!.stops.length).toBe(0);
    expect(w.accounts[D]!.positions['EQ:ACME']!.qty).toBe(9_900);
    expect(bestBid(w.books['EQ:ACME']!)).toBeCloseTo(9.4);
  });
});
