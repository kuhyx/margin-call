import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';

void applyTimelineAction(WorldState w, TimelineAction a) {
  switch (a) {
    case DemandShockAction():
      final e = w.economies[a.economyId];
      if (e != null) e.demandShock = a.value;
      return;
    case SetPolicyAction():
      final e = w.economies[a.economyId];
      if (e == null) return;
      e.policyMode = a.mode;
      if (a.rate != null) e.manualRate = a.rate!;
      return;
    case HypeAction():
      for (final ag in w.agents) {
        if (ag is MomentumChaserState && a.agentIds.contains(ag.id)) {
          ag.hype = a.value;
        }
      }
      return;
    case CommodityFlowsAction():
      final c = w.commodities[a.commodityId];
      if (c == null) return;
      // The generated CommodityState stores these flows as int (every
      // scenario uses whole numbers).
      if (a.production != null) c.productionPerTick = a.production!.toInt();
      if (a.consumption != null) {
        c.consumptionPerTick = a.consumption!.toInt();
      }
      return;
    case RevenueShockAction():
      for (final id in a.companyIds) {
        final c = w.companies[id];
        if (c != null) c.revenueRunRate *= a.factor;
      }
      return;
    case PropertyShockAction():
      final pm = w.propertyMarkets[a.economyId];
      if (pm != null) pm.momentum = a.momentum;
      return;
    case MarginTermsAction():
      for (final id in a.accountIds) {
        final acct = w.accounts[id];
        if (acct != null) acct.margin.maintenanceRatio = a.maintenanceRatio;
      }
      return;
    case NewsAction():
      emit(w, 'INFO', a.headline);
      return;
  }
}
