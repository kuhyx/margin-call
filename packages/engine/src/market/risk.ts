/** Pre-trade risk checks: cash/inventory for cash accounts, buying power + borrow for margin accounts. */
import type { Account, Instrument, OrderTag, Side, WorldState } from '../core/types';
import { buyingPower } from '../accounts/valuation';

const EPS = 1e-9;

/**
 * Pre-trade risk: cash accounts need cash/inventory; margin accounts need
 * buying power and an available borrow for shorts. Returns max allowed qty.
 */
export function maxAllowedQty(w: WorldState, acct: Account, inst: Instrument, side: Side, qty: number, estPrice: number, tag: OrderTag): number {
  if (acct.unlimited || tag === 'LIQUIDATION' || tag === 'EXPIRY') return qty;
  if (acct.status === 'BANKRUPT') return 0;
  const held = acct.positions[inst.id]?.qty ?? 0;
  const unit = Math.abs(estPrice) * inst.multiplier;
  if (side === 'SELL') {
    const closing = Math.max(0, Math.min(qty, held));
    let openShort = qty - closing;
    if (openShort > EPS) {
      if (!acct.margin.enabled || !inst.shortable) openShort = 0;
      else {
        const supply = shortableSupply(w, inst);
        const room = Math.max(0, supply * inst.maxShortInterest - inst.shortInterest);
        openShort = Math.min(openShort, room);
        if (unit > 0) openShort = Math.min(openShort, Math.max(0, buyingPower(w, acct)) / unit);
      }
    }
    return closing + Math.max(0, openShort);
  }
  // BUY
  const covering = Math.max(0, Math.min(qty, -held));
  let open = qty - covering;
  if (open > EPS && estPrice > 0) {
    const cap = acct.margin.enabled ? Math.max(0, buyingPower(w, acct)) : Math.max(0, acct.cash);
    open = Math.min(open, cap / unit);
  }
  return covering + Math.max(0, open);
}

export function shortableSupply(w: WorldState, inst: Instrument): number {
  switch (inst.kind) {
    case 'EQUITY':
      return inst.floatShares;
    case 'FX_SPOT': {
      const econ = w.economies[inst.baseEconomyId];
      return econ?.fx?.m0Supply ?? 0;
    }
    case 'BOND':
    case 'MBS':
    case 'ETF':
      return inst.unitsOutstanding;
    case 'PREFERRED':
      return inst.sharesOutstanding;
    case 'FUTURE':
      return Number.POSITIVE_INFINITY; // futures shorts are new contracts, not borrows
  }
}
