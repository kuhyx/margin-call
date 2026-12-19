import type { TimelineAction, WorldState } from '../core/types';
import { emit } from '../core/world';

export function applyTimelineAction(w: WorldState, a: TimelineAction): void {
  switch (a.type) {
    case 'DEMAND_SHOCK': {
      const e = w.economies[a.economyId];
      if (e) e.demandShock = a.value;
      return;
    }
    case 'SET_POLICY': {
      const e = w.economies[a.economyId];
      if (!e) return;
      e.policyMode = a.mode;
      if (a.rate !== undefined) e.manualRate = a.rate;
      return;
    }
    case 'HYPE':
      for (const ag of w.agents) if (ag.kind === 'MomentumChaser' && a.agentIds.includes(ag.id)) ag.hype = a.value;
      return;
    case 'COMMODITY_FLOWS': {
      const c = w.commodities[a.commodityId];
      if (!c) return;
      if (a.production !== undefined) c.productionPerTick = a.production;
      if (a.consumption !== undefined) c.consumptionPerTick = a.consumption;
      return;
    }
    case 'REVENUE_SHOCK':
      for (const id of a.companyIds) {
        const c = w.companies[id];
        if (c) c.revenueRunRate *= a.factor;
      }
      return;
    case 'PROPERTY_SHOCK': {
      const pm = w.propertyMarkets[a.economyId];
      if (pm) pm.momentum = a.momentum;
      return;
    }
    case 'MARGIN_TERMS':
      for (const id of a.accountIds) {
        const acct = w.accounts[id];
        if (acct) acct.margin.maintenanceRatio = a.maintenanceRatio;
      }
      return;
    case 'NEWS':
      emit(w, 'INFO', a.headline);
      return;
  }
}
