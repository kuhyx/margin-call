/// AI agents. Each agent is pure data (serializable) + a step function keyed by
/// `kind`. Agents only influence prices by submitting orders to the LOB.
library;

import 'package:margin_call/engine/agents/commercial.dart';
import 'package:margin_call/engine/agents/liquidity.dart';
import 'package:margin_call/engine/agents/traders.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/macro/fx.dart';

void stepAgent(WorldState w, AgentState a) {
  if (!a.active) return;
  final acct = w.accounts[a.accountId];
  if (acct == null || acct.status == 'BANKRUPT') return;
  switch (a) {
    case MarketMakerState():
      return stepMarketMaker(w, a);
    case OptionsDeltaHedgerState():
      return stepDeltaHedger(w, a);
    case FundamentalValueFundState():
      return stepValueFund(w, a);
    case MomentumChaserState():
      return stepMomentum(w, a);
    case NoiseTraderState():
      return stepNoise(w, a);
    case CommodityHedgerState():
      return stepCommodityHedger(w, a);
    case CommercialBankAIState():
      return stepBank(w, a);
    case CentralBankDeskState():
      final e = w.economies[a.economyId];
      if (e != null) runFxDesk(w, e);
      return;
  }
}
