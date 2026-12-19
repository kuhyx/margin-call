/** Real-economy agents: CommercialCommodityHedger and CommercialBankAI. */
import { TICKS_PER_DAY } from '../core/clock';
import { clamp } from '../core/math';
import type { CommercialBankAIState, CommodityHedgerState, FutureInstrument, WorldState } from '../core/types';
import { emit, getAccount } from '../core/world';
import { cancelAllForAccount, sideLiquidity } from '../market/orderbook';
import { submitOrder } from '../market/exchange';
import { markPrice } from '../market/pricing';
import { balanceSheet } from '../accounts/valuation';
import { currentStorageCost, freeStorage } from '../instruments/commodityMath';
import { bankCapitalRatio, declareBankruptcy } from '../corporate/accounting';

// ─────────────── CommercialCommodityHedger (producer / storage operator / consumer) ───────────────

export function stepCommodityHedger(w: WorldState, a: CommodityHedgerState): void {
  const acct = getAccount(w, a.accountId);
  const c = w.commodities[a.commodityId];
  if (!c) return;
  const lease = acct.storage[c.id];
  if (lease) {
    if (a.role === 'PRODUCER') lease.inventory = Math.min(lease.capacity, lease.inventory + a.flowPerTick);
    if (a.role === 'CONSUMER') lease.inventory = Math.max(0, lease.inventory - a.flowPerTick);
  }
  const live = Object.values(w.instruments)
    .filter((i): i is FutureInstrument => i.kind === 'FUTURE' && i.commodityId === c.id && !i.settled && !i.delisted)
    .sort((x, y) => x.expiryTick - y.expiryTick);
  const front = live[0];
  const next = live[1];
  if (!front) return;
  for (const f of live) cancelAllForAccount(w.books[f.id]!, acct.id, 'AGENT');
  const storageCost = currentStorageCost(w, c.id);
  if (a.role === 'STORAGE' && next) {
    // Cash-and-carry: buy front (take delivery into free tanks) if front < next − carry − margin.
    const ticksCarry = Math.max(1, next.expiryTick - front.expiryTick);
    const carry = storageCost * ticksCarry;
    const room = freeStorage(w, acct.id, c.id) / front.contractSize;
    const held = acct.positions[front.id]?.qty ?? 0;
    const capacityLeft = room - Math.max(0, held);
    const nextPx = markPrice(w, next.id);
    const bidPx = nextPx - carry - a.carryMargin;
    if (capacityLeft > 0.5) {
      submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: front.id, side: 'BUY', qty: Math.min(a.clip, capacityLeft), price: bidPx, tag: 'AGENT' });
      const hedge = acct.positions[next.id]?.qty ?? 0;
      if (hedge > -held * a.hedgeRatio - 0.5)
        submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: next.id, side: 'SELL', qty: Math.min(a.clip, held * a.hedgeRatio + hedge + 1), price: nextPx, tag: 'AGENT' });
    }
  } else if (a.role === 'PRODUCER') {
    // Hedge expected production by selling the next contract.
    const target = next ?? front;
    const held = acct.positions[target.id]?.qty ?? 0;
    const want = -((lease?.inventory ?? 0) / target.contractSize) * a.hedgeRatio;
    if (held > want + 0.5)
      submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: target.id, side: 'SELL', qty: Math.min(a.clip, held - want), price: markPrice(w, target.id), tag: 'AGENT' });
  } else if (a.role === 'CONSUMER') {
    const target = next ?? front;
    const held = acct.positions[target.id]?.qty ?? 0;
    const want = (a.flowPerTick * 60 * a.hedgeRatio) / target.contractSize;
    if (held < want - 0.5)
      submitOrder(w, { type: 'LIMIT', accountId: acct.id, instrumentId: target.id, side: 'BUY', qty: Math.min(a.clip, want - held), price: markPrice(w, target.id), tag: 'AGENT' });
  }
}

// ─────────────── CommercialBankAI: deposit confidence, runs, call loans, fire sales ───────────────

export function stepBank(w: WorldState, a: CommercialBankAIState): void {
  const c = w.companies[a.companyId];
  if (!c?.bank || c.status !== 'ACTIVE') return;
  const acct = getAccount(w, c.accountId);
  const bank = c.bank;
  const cap = bankCapitalRatio(w, c);
  if (w.tick % TICKS_PER_DAY === 0) {
    const stress = clamp((bank.minCapitalRatio * 1.5 - cap) / (bank.minCapitalRatio * 1.5), 0, 1);
    const econ = w.economies[c.economyId];
    const panic = Math.max(0, -(econ?.outputGap ?? 0)) * 2;
    bank.confidence = clamp(bank.confidence + 0.05 * (1 - bank.confidence) - 0.25 * stress - 0.05 * panic, 0, 1);
    if (!bank.runActive && bank.confidence < 0.5) {
      bank.runActive = true;
      w.counters.bankRuns += 1;
      emit(w, 'BANK_RUN', `BANK RUN at ${c.name}: depositors queue as capital ratio hits ${(cap * 100).toFixed(1)}%`, { companyId: c.id, capitalRatio: cap }, 'critical');
    }
    if (bank.runActive) {
      const outflow = bank.deposits * bank.runSpeed * (1 - bank.confidence);
      const wholesale = bank.wholesaleFunding * 0.15 * (1 - bank.confidence);
      bank.deposits -= outflow;
      bank.wholesaleFunding -= wholesale;
      acct.cash -= outflow + wholesale;
      w.accounts[w.systemAccountId]!.cash += outflow + wholesale;
    }
  }
  if (!a.loansCalled && bank.confidence < a.callLoansBelowConfidence) {
    a.loansCalled = true;
    let n = 0;
    for (const cl of Object.values(w.accounts))
      if (cl.margin.lenderBankCompanyId === c.id) {
        cl.margin.maintenanceRatio = Math.max(cl.margin.maintenanceRatio, a.calledMaintenanceRatio);
        cl.margin.initialRatio = Math.max(cl.margin.initialRatio, a.calledMaintenanceRatio * 1.2);
        n++;
      }
    emit(w, 'LOANS_CALLED', `${c.name} calls in broker loans: margin requirement raised to ${(a.calledMaintenanceRatio * 100).toFixed(0)}% for ${n} accounts`, { companyId: c.id }, 'critical');
  }
  // Liquidity: fire-sale securities when cash is negative.
  if (acct.cash < 0) {
    for (const [iid, p] of Object.entries(acct.positions)) {
      if (p.qty <= 0 || acct.cash >= 0) continue;
      const book = w.books[iid];
      const inst = w.instruments[iid];
      if (!book || !inst?.listed || inst.delisted) continue;
      const qty = Math.min(p.qty, a.fireSaleClip, sideLiquidity(book, 'BUY') * 0.5);
      if (qty > 0) submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: iid, side: 'SELL', qty, tag: 'LIQUIDATION' });
    }
  }
  const bs = balanceSheet(w, acct);
  if (bank.runActive && acct.cash < -0.02 * bank.initialDeposits && bs.longValue < 1) declareBankruptcy(w, c, 'bank run');
}
