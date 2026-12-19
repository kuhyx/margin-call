/**
 * Tax jurisdictions.
 *
 *  ONSHORE_HIGH_TAX : 25% corporate tax, 20% capital gains (individuals),
 *                     15% dividend withholding, interest is deductible (tax shield).
 *  HOLDING_HAVEN    : participation exemption — 0% on dividends & gains from ≥10%
 *                     subsidiaries; 10% on other income. Treaty partner of ONSHORE.
 *  OFFSHORE_HAVEN   : 0% tax, but any onshore → offshore transfer suffers a 25%
 *                     punitive transfer tax unless routed through a treaty haven.
 */
import type { Entity, Jurisdiction } from '../core/types';

export interface JurisdictionRules {
  corporateRate: number;
  capitalGainsRate: number;
  /** Withholding on dividends paid *out of* this jurisdiction to non-treaty recipients. */
  dividendWithholding: number;
  interestDeductible: boolean;
  participationExemptionThreshold: number | null;
  /** Rate on non-exempt income for havens. */
  residualRate: number;
  treatyPartners: Jurisdiction[];
  /** Punitive tax applied when cash leaves an ONSHORE entity directly to this jurisdiction. */
  inboundTransferTaxFromOnshore: number;
}

export const JURISDICTIONS: Record<Jurisdiction, JurisdictionRules> = {
  ONSHORE_HIGH_TAX: {
    corporateRate: 0.25,
    capitalGainsRate: 0.2,
    dividendWithholding: 0.15,
    interestDeductible: true,
    participationExemptionThreshold: null,
    residualRate: 0.25,
    treatyPartners: ['HOLDING_HAVEN'],
    inboundTransferTaxFromOnshore: 0,
  },
  HOLDING_HAVEN: {
    corporateRate: 0.1,
    capitalGainsRate: 0,
    dividendWithholding: 0,
    interestDeductible: true,
    participationExemptionThreshold: 0.1,
    residualRate: 0.1,
    treatyPartners: ['ONSHORE_HIGH_TAX', 'OFFSHORE_HAVEN'],
    inboundTransferTaxFromOnshore: 0,
  },
  OFFSHORE_HAVEN: {
    corporateRate: 0,
    capitalGainsRate: 0,
    dividendWithholding: 0,
    interestDeductible: false,
    participationExemptionThreshold: null,
    residualRate: 0,
    treatyPartners: [],
    inboundTransferTaxFromOnshore: 0.25,
  },
};

/**
 * Tax withheld on a dividend (or upstream cash transfer) from `payer` to `recipient`.
 * `stakeFraction` is the recipient's ownership of the payer.
 */
export function withholdingRate(payer: Jurisdiction, recipient: Entity, stakeFraction: number): number {
  if (payer !== 'ONSHORE_HIGH_TAX') return 0;
  const rj = recipient.jurisdiction;
  if (recipient.kind === 'COMPANY') {
    if (rj === 'ONSHORE_HIGH_TAX') return 0; // domestic: taxed as income instead
    if (rj === 'OFFSHORE_HAVEN') return JURISDICTIONS.OFFSHORE_HAVEN.inboundTransferTaxFromOnshore;
    if (rj === 'HOLDING_HAVEN') {
      const thr = JURISDICTIONS.HOLDING_HAVEN.participationExemptionThreshold ?? 1;
      return stakeFraction >= thr ? 0 : JURISDICTIONS.ONSHORE_HIGH_TAX.dividendWithholding;
    }
  }
  if (recipient.kind === 'PLAYER' && rj === 'OFFSHORE_HAVEN') return JURISDICTIONS.OFFSHORE_HAVEN.inboundTransferTaxFromOnshore;
  return JURISDICTIONS.ONSHORE_HIGH_TAX.dividendWithholding;
}

/** Is a dividend received from a subsidiary held at `stakeFraction` exempt for the recipient? */
export function dividendExempt(recipient: Jurisdiction, stakeFraction: number): boolean {
  const thr = JURISDICTIONS[recipient].participationExemptionThreshold;
  if (recipient === 'OFFSHORE_HAVEN') return true;
  return thr !== null && stakeFraction >= thr;
}

export interface TaxComputation {
  taxableBeforeLosses: number;
  lossUsed: number;
  newCarryforward: number;
  tax: number;
  rate: number;
}

/** Apply loss carryforward and the jurisdiction rate to taxable income. */
export function computeCorporateTax(j: Jurisdiction, taxable: number, carryforward: number): TaxComputation {
  const rules = JURISDICTIONS[j];
  const rate = j === 'ONSHORE_HIGH_TAX' ? rules.corporateRate : rules.residualRate;
  if (taxable <= 0) {
    return { taxableBeforeLosses: taxable, lossUsed: 0, newCarryforward: carryforward - taxable, tax: 0, rate };
  }
  const lossUsed = Math.min(carryforward, taxable);
  const tax = (taxable - lossUsed) * rate;
  return { taxableBeforeLosses: taxable, lossUsed, newCarryforward: carryforward - lossUsed, tax, rate };
}

/** Tax on a direct cash transfer (management fee / upstream loan) between entities. */
export function transferTaxRate(from: Jurisdiction, to: Jurisdiction): number {
  if (from === 'ONSHORE_HIGH_TAX' && to === 'OFFSHORE_HAVEN') return JURISDICTIONS.OFFSHORE_HAVEN.inboundTransferTaxFromOnshore;
  return 0;
}
