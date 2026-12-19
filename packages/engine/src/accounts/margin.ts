/**
 * Maintenance-margin engine, run every tick.
 *
 *   Margin_Ratio = (Total_Assets − Total_Debt) / Total_Assets
 *
 * A breach fires real MARKET orders (tag LIQUIDATION) on the LOB, largest
 * exposures first, sized to restore the initial ratio:
 *   (E)/(A − D) = initial  ⇒  D = A − E / initial
 * Liquidation per instrument per tick is capped by visible book depth so that
 * cascades unfold over several ticks (and trigger *other* accounts' calls).
 * Accounts whose equity goes negative are wiped; the deficit is a loss to the
 * lending bank (call-money loan write-off).
 */
import type { Account, Id, WorldState } from '../core/types';
import { emit } from '../core/world';
import { submitOrder } from '../market/exchange';
import { sideLiquidity, cancelAddingOrders } from '../market/orderbook';
import { markPrice } from '../market/pricing';
import { tradeOption } from '../instruments/optionsMath';
import { balanceSheet } from './valuation';

const MAX_BOOK_SHARE = 0.5;

export function runMarginChecks(w: WorldState): void {
  for (const acct of Object.values(w.accounts)) {
    if (!acct.margin.enabled || acct.unlimited || acct.status === 'BANKRUPT') continue;
    checkAccount(w, acct);
  }
}

export function checkAccount(w: WorldState, acct: Account): void {
  const bs = balanceSheet(w, acct);
  if (bs.totalDebt <= 1e-6) {
    if (acct.status === 'LIQUIDATING') acct.status = 'ACTIVE';
    return;
  }
  if (bs.marginRatio >= acct.margin.maintenanceRatio) {
    if (acct.status === 'LIQUIDATING' && bs.marginRatio >= Math.min(acct.margin.initialRatio, acct.margin.maintenanceRatio * 1.25)) acct.status = 'ACTIVE';
    return;
  }
  if (acct.status !== 'LIQUIDATING') {
    acct.status = 'LIQUIDATING';
    acct.stats.marginCalls += 1;
    w.counters.marginCalls += 1;
    emit(
      w,
      'MARGIN_CALL',
      `MARGIN CALL: ${acct.name} at ${(bs.marginRatio * 100).toFixed(1)}% (maintenance ${(acct.margin.maintenanceRatio * 100).toFixed(0)}%) — forced liquidation`,
      { accountId: acct.id, marginRatio: bs.marginRatio, equity: bs.equity },
      acct.ownerId === w.playerEntityId ? 'critical' : 'warn',
    );
  }
  // Pull this account's resting orders that would add exposure so they cannot
  // re-lever the book; orders that shrink a position (a short's bids) stay.
  for (const b of Object.values(w.books)) cancelAddingOrders(b, acct);
  const target = Math.max(acct.margin.initialRatio, acct.margin.maintenanceRatio * 1.5);
  const wipeout = bs.equity <= 0;
  let toReduce = wipeout ? Number.POSITIVE_INFINITY : Math.max(0, bs.totalAssets - bs.equity / target);
  liquidate(w, acct, toReduce, (reduced) => {
    toReduce -= reduced;
    return toReduce > 0;
  });
  const after = balanceSheet(w, acct);
  if (after.equity < 0 && after.grossExposure < 1e-6 && after.loansPayable < 1e-6) writeOff(w, acct, -after.equity);
}

function liquidate(w: WorldState, acct: Account, _amount: number, onReduced: (notional: number) => boolean): void {
  const exposures: Array<{ id: Id; value: number; qty: number }> = [];
  for (const [iid, p] of Object.entries(acct.positions)) {
    if (p.qty === 0) continue;
    const inst = w.instruments[iid];
    if (!inst || !inst.listed || inst.delisted || inst.halted) continue;
    exposures.push({ id: iid, value: Math.abs(p.qty * markPrice(w, iid) * inst.multiplier), qty: p.qty });
  }
  exposures.sort((a, b) => b.value - a.value || a.id.localeCompare(b.id));
  // Long options are sold back to the dealer first (cheapest de-risking).
  for (const op of Object.values(acct.options)) {
    if (op.qty > 0) tradeOption(w, acct.id, op.seriesId, 'SELL', op.qty);
  }
  for (const e of exposures) {
    const inst = w.instruments[e.id]!;
    const book = w.books[e.id];
    if (!book) continue;
    const side = e.qty > 0 ? 'SELL' : 'BUY';
    const px = Math.max(1e-9, Math.abs(markPrice(w, e.id)) * inst.multiplier);
    const avail = sideLiquidity(book, side === 'SELL' ? 'BUY' : 'SELL');
    const want = Math.abs(e.qty);
    const qty = Math.min(want, Math.max(avail * MAX_BOOK_SHARE, Math.min(want, 1)));
    if (qty <= 0) continue;
    const res = submitOrder(w, { type: 'MARKET', accountId: acct.id, instrumentId: e.id, side, qty, tag: 'LIQUIDATION' });
    if (res.filledQty > 0) {
      acct.stats.forcedLiquidationQty += res.filledQty;
      const notional = res.filledQty * Math.abs(res.avgPrice ?? 0) * inst.multiplier;
      acct.stats.forcedLiquidationNotional += notional;
      w.counters.forcedLiquidations += 1;
      w.counters.forcedLiquidationNotional += notional;
      emit(w, 'FORCED_LIQUIDATION', `${acct.name} forced to ${side === 'SELL' ? 'sell' : 'buy back'} ${res.filledQty.toFixed(0)} ${inst.symbol} @ ${(res.avgPrice ?? 0).toFixed(2)}`, {
        accountId: acct.id,
        instrumentId: e.id,
        qty: res.filledQty,
        side,
        price: res.avgPrice ?? 0,
      }, 'warn');
      if (!onReduced(res.filledQty * px)) return;
    }
  }
}

/** Negative equity after full liquidation: lender eats the loss, account is closed. */
function writeOff(w: WorldState, acct: Account, deficit: number): void {
  const lenderId = acct.margin.lenderBankCompanyId;
  const bank = lenderId ? w.companies[lenderId] : undefined;
  if (bank?.bank && acct.cash < 0) {
    const loss = Math.min(deficit, -acct.cash);
    bank.bank.loanLosses += loss;
    bank.bank.callLoansFunded = Math.max(0, bank.bank.callLoansFunded - loss);
    bank.accruals.otherIncome -= loss;
  } else {
    const sys = w.accounts[w.systemAccountId];
    if (sys) sys.cash -= deficit;
  }
  acct.cash += deficit;
  acct.status = 'BANKRUPT';
  w.counters.bankruptcies += 1;
  emit(w, 'ACCOUNT_BANKRUPT', `${acct.name} wiped out — ${deficit.toFixed(0)} deficit written off by ${bank?.name ?? 'the clearing house'}`, {
    accountId: acct.id,
    deficit,
  }, 'critical');
}
