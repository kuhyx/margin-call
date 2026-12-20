/**
 * AI agents. Each agent is pure data (serializable) + a step function keyed by
 * `kind`. Agents only influence prices by submitting orders to the LOB.
 */
import type { AgentState, WorldState } from '../core/types';
import { runFxDesk } from '../macro/fx';
import { stepDeltaHedger, stepMarketMaker } from './liquidity';
import { stepMomentum, stepNoise, stepValueFund } from './traders';
import { stepBank, stepCommodityHedger } from './commercial';

export function stepAgent(w: WorldState, a: AgentState): void {
  if (!a.active) return;
  const acct = w.accounts[a.accountId];
  if (!acct || acct.status === 'BANKRUPT') return;
  switch (a.kind) {
    case 'MarketMaker':
      return stepMarketMaker(w, a);
    case 'OptionsDeltaHedger':
      return stepDeltaHedger(w, a);
    case 'FundamentalValueFund':
      return stepValueFund(w, a);
    case 'MomentumChaser':
      return stepMomentum(w, a);
    case 'NoiseTrader':
      return stepNoise(w, a);
    case 'CommercialCommodityHedger':
      return stepCommodityHedger(w, a);
    case 'CommercialBankAI':
      return stepBank(w, a);
    case 'CentralBankDesk': {
      const e = w.economies[a.economyId];
      if (e) runFxDesk(w, e);
      return;
    }
  }
}
