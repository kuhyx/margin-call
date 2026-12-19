/// Tax jurisdictions.
///
///  ONSHORE_HIGH_TAX : 25% corporate tax, 20% capital gains (individuals),
///                     15% dividend withholding, interest is deductible (tax
///                     shield).
///  HOLDING_HAVEN    : participation exemption — 0% on dividends & gains from
///                     ≥10% subsidiaries; 10% on other income. Treaty partner
///                     of ONSHORE.
///  OFFSHORE_HAVEN   : 0% tax, but any onshore → offshore transfer suffers a
///                     25% punitive transfer tax unless routed through a
///                     treaty haven.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';

class JurisdictionRules {
  const JurisdictionRules({
    required this.corporateRate,
    required this.capitalGainsRate,
    required this.dividendWithholding,
    required this.interestDeductible,
    required this.participationExemptionThreshold,
    required this.residualRate,
    required this.treatyPartners,
    required this.inboundTransferTaxFromOnshore,
  });

  final double corporateRate;
  final double capitalGainsRate;

  /// Withholding on dividends paid *out of* this jurisdiction to non-treaty
  /// recipients.
  final double dividendWithholding;
  final bool interestDeductible;
  final double? participationExemptionThreshold;

  /// Rate on non-exempt income for havens.
  final double residualRate;
  final List<String> treatyPartners;

  /// Punitive tax applied when cash leaves an ONSHORE entity directly to this
  /// jurisdiction.
  final double inboundTransferTaxFromOnshore;
}

const Map<String, JurisdictionRules> jurisdictions = {
  'ONSHORE_HIGH_TAX': JurisdictionRules(
    corporateRate: 0.25,
    capitalGainsRate: 0.2,
    dividendWithholding: 0.15,
    interestDeductible: true,
    participationExemptionThreshold: null,
    residualRate: 0.25,
    treatyPartners: ['HOLDING_HAVEN'],
    inboundTransferTaxFromOnshore: 0,
  ),
  'HOLDING_HAVEN': JurisdictionRules(
    corporateRate: 0.1,
    capitalGainsRate: 0,
    dividendWithholding: 0,
    interestDeductible: true,
    participationExemptionThreshold: 0.1,
    residualRate: 0.1,
    treatyPartners: ['ONSHORE_HIGH_TAX', 'OFFSHORE_HAVEN'],
    inboundTransferTaxFromOnshore: 0,
  ),
  'OFFSHORE_HAVEN': JurisdictionRules(
    corporateRate: 0,
    capitalGainsRate: 0,
    dividendWithholding: 0,
    interestDeductible: false,
    participationExemptionThreshold: null,
    residualRate: 0,
    treatyPartners: [],
    inboundTransferTaxFromOnshore: 0.25,
  ),
};

JurisdictionRules get _onshore => jurisdictions['ONSHORE_HIGH_TAX']!;
JurisdictionRules get _holding => jurisdictions['HOLDING_HAVEN']!;
JurisdictionRules get _offshore => jurisdictions['OFFSHORE_HAVEN']!;

/// Tax withheld on a dividend (or upstream cash transfer) from `payer` to
/// `recipient`. `stakeFraction` is the recipient's ownership of the payer.
double withholdingRate(String payer, Entity recipient, double stakeFraction) {
  if (payer != 'ONSHORE_HIGH_TAX') return 0;
  final rj = recipient.jurisdiction;
  if (recipient.kind == 'COMPANY') {
    if (rj == 'ONSHORE_HIGH_TAX') return 0; // domestic: taxed as income instead
    if (rj == 'OFFSHORE_HAVEN') return _offshore.inboundTransferTaxFromOnshore;
    if (rj == 'HOLDING_HAVEN') {
      final thr = _holding.participationExemptionThreshold ?? 1;
      return stakeFraction >= thr ? 0 : _onshore.dividendWithholding;
    }
  }
  if (recipient.kind == 'PLAYER' && rj == 'OFFSHORE_HAVEN') {
    return _offshore.inboundTransferTaxFromOnshore;
  }
  return _onshore.dividendWithholding;
}

/// Is a dividend received from a subsidiary held at `stakeFraction` exempt
/// for the recipient?
bool dividendExempt(String recipient, double stakeFraction) {
  final thr = jurisdictions[recipient]!.participationExemptionThreshold;
  if (recipient == 'OFFSHORE_HAVEN') return true;
  return thr != null && stakeFraction >= thr;
}

class TaxComputation {
  TaxComputation({
    required this.taxableBeforeLosses,
    required this.lossUsed,
    required this.newCarryforward,
    required this.tax,
    required this.rate,
  });

  double taxableBeforeLosses;
  double lossUsed;
  double newCarryforward;
  double tax;
  double rate;
}

/// Apply loss carryforward and the jurisdiction rate to taxable income.
TaxComputation computeCorporateTax(
  String j,
  double taxable,
  double carryforward,
) {
  final rules = jurisdictions[j]!;
  final rate = j == 'ONSHORE_HIGH_TAX'
      ? rules.corporateRate
      : rules.residualRate;
  if (taxable <= 0) {
    return TaxComputation(
      taxableBeforeLosses: taxable,
      lossUsed: 0,
      newCarryforward: carryforward - taxable,
      tax: 0,
      rate: rate,
    );
  }
  final lossUsed = math.min(carryforward, taxable);
  final tax = (taxable - lossUsed) * rate;
  return TaxComputation(
    taxableBeforeLosses: taxable,
    lossUsed: lossUsed,
    newCarryforward: carryforward - lossUsed,
    tax: tax,
    rate: rate,
  );
}

/// Tax on a direct cash transfer (management fee / upstream loan) between
/// entities.
double transferTaxRate(String from, String to) {
  if (from == 'ONSHORE_HIGH_TAX' && to == 'OFFSHORE_HAVEN') {
    return _offshore.inboundTransferTaxFromOnshore;
  }
  return 0;
}
