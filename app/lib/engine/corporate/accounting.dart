// Quarterly corporate accounting:
//   Revenue -> EBITDA -> (-D&A) EBIT -> (-interest +investment income) EBT
//   -> (-tax) Net_Income
// plus dividends (with withholding / participation exemption), bond coupons,
// credit ratings, covenant tests and the bankruptcy waterfall.
import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/accounting_part2.dart';
import 'package:margin_call/engine/corporate/ownership.dart';
import 'package:margin_call/engine/corporate/ratings.dart';
import 'package:margin_call/engine/corporate/tax.dart';

export 'package:margin_call/engine/corporate/accounting_part2.dart';
export 'package:margin_call/engine/corporate/bankruptcy.dart'
    show declareBankruptcy;
export 'package:margin_call/engine/corporate/ratings.dart'
    show
        annualEbitdaEstimate,
        bankCapitalRatio,
        modelRating,
        reviewRating,
        setCompanyRating;

QuarterAccruals emptyAccruals() => QuarterAccruals(
  interestExpense: 0,
  interestIncome: 0,
  dividendIncome: 0,
  exemptDividendIncome: 0,
  realizedGains: 0,
  exemptGains: 0,
  otherIncome: 0,
  dividendsPaid: 0,
);

/// Run once per quarter for every active company.
void runQuarterEnd(WorldState w) {
  final order = w.companies.values.where((c) => c.status == 'ACTIVE').toList();
  final statements = <String, IncomeStatement>{};
  for (final c in order) {
    statements[c.id] = _closeBooks(w, c);
  }
  // Equity-method pickup (20-49.9%) after every company has closed.
  for (final e in ownershipEdges(w, 0.2)) {
    if (e.classification != 'EQUITY_METHOD') continue;
    final owner = w.entities[e.ownerEntityId];
    final investee = statements[e.companyId];
    final ownerCo = owner?.companyId;
    if (ownerCo == null || ownerCo.isEmpty || investee == null) continue;
    final st = statements[ownerCo];
    if (st == null) continue;
    final share = e.fraction * (investee.netIncome - investee.dividendsPaid);
    st
      ..equityMethodIncome += share
      ..netIncome += share;
  }
  for (final c in order) {
    if (c.status != 'ACTIVE') continue;
    payDividends(w, c, statements[c.id]);
  }
  for (final c in order) {
    if (c.status != 'ACTIVE') continue;
    reviewRating(w, c);
    testCovenants(w, c);
    testSolvency(w, c);
  }
  for (final c in order) {
    final st = statements[c.id];
    if (st == null) continue;
    c.retainedEarnings += st.netIncome - st.dividendsPaid;
    c.statements.add(st);
    if (c.statements.length > 40) c.statements.removeAt(0);
    c.accruals = emptyAccruals();
    refreshUnlistedReference(w, c);
  }
}

IncomeStatement _closeBooks(WorldState w, Company c) {
  final econ = w.economies[c.economyId];
  final acct = getAccount(w, c.accountId);
  final gap = econ?.outputGap ?? 0;
  final revenue = c.operatingAssets > 0
      ? (c.revenueRunRate / 4) * math.max(0, 1 + c.gdpBeta * gap)
      : 0.0;
  c.revenueRunRate *= 1 + c.revenueGrowth / 4;
  final ebitda = revenue * c.ebitdaMargin;
  // Replaced by equal maintenance capex.
  final depreciation = (c.operatingAssets * c.depreciationRate) / 4;
  final ebit = ebitda - depreciation;
  acct.cash += ebit; // operating cash flow net of maintenance capex
  final a = c.accruals;
  final rules = jurisdictions[c.jurisdiction]!;
  final deductibleInterest = rules.interestDeductible ? a.interestExpense : 0.0;
  final ebt =
      ebit -
      a.interestExpense +
      a.interestIncome +
      a.dividendIncome +
      a.exemptDividendIncome +
      a.realizedGains +
      a.exemptGains +
      a.otherIncome;
  final taxableIncome =
      ebit -
      deductibleInterest +
      a.interestIncome +
      a.dividendIncome +
      a.realizedGains +
      a.otherIncome;
  final tc = computeCorporateTax(
    c.jurisdiction,
    taxableIncome,
    c.taxLossCarryforward,
  );
  c.taxLossCarryforward = tc.newCarryforward;
  acct.cash -= tc.tax;
  acct.stats.taxesPaid += tc.tax;
  final sys = w.accounts[w.systemAccountId];
  if (sys != null) sys.cash += tc.tax;
  final st = IncomeStatement(
    tick: w.tick,
    label: _quarterLabel(w),
    revenue: revenue,
    ebitda: ebitda,
    depreciation: depreciation,
    ebit: ebit,
    interestExpense: a.interestExpense,
    interestIncome: a.interestIncome,
    dividendIncome: a.dividendIncome,
    exemptDividendIncome: a.exemptDividendIncome,
    realizedGains: a.realizedGains,
    exemptGains: a.exemptGains,
    otherIncome: a.otherIncome,
    ebt: ebt,
    equityMethodIncome: 0,
    taxableIncome: taxableIncome,
    lossCarryforwardUsed: tc.lossUsed,
    tax: tc.tax,
    netIncome: ebt - tc.tax,
    taxShield: deductibleInterest * tc.rate,
    dividendsPaid: 0,
  );
  if (tc.tax > 0 || tc.lossUsed > 0) {
    emit(
      w,
      'TAX',
      '${c.name} pays ${jsFixed(tc.tax, 0)} tax (${c.jurisdiction}); '
          'interest shield ${jsFixed(st.taxShield, 0)}',
      {
        'companyId': c.id,
        'tax': tc.tax,
        'shield': st.taxShield,
        'lossUsed': tc.lossUsed,
      },
    );
  }
  return st;
}

String _quarterLabel(WorldState w) {
  final q = (((w.tick - 1).remainder(240)) / ticksPerQuarter).floor() + 1;
  final y = w.startYear + ((w.tick - 1) / 240).floor();
  return '$y Q$q';
}

/// Pay the declared dividend to every holder (shorts pay manufactured
/// dividends).
double payDividends(WorldState w, Company c, IncomeStatement? st) {
  final acct = getAccount(w, c.accountId);
  final dps = c.dividendPerShare;
  if (dps <= 0) return 0;
  final total = dps * c.sharesOutstanding;
  if (acct.cash < total) {
    emit(w, 'DIVIDEND', '${c.name} skips its dividend (insufficient cash)', {
      'companyId': c.id,
    }, 'warn');
    return 0;
  }
  final sys = getAccount(w, w.systemAccountId);
  var paid = 0.0;
  for (final holder in w.accounts.values) {
    if (holder.id == acct.id) continue;
    final q = holder.positions[c.equityId]?.qty ?? 0;
    if (q == 0) continue;
    final gross = q * dps;
    if (q < 0) {
      holder.cash += gross; // short pays manufactured dividend to lenders
      sys.cash -= gross;
      continue;
    }
    final recipient = w.entities[holder.ownerId];
    final stake = q / math.max(1, c.sharesOutstanding);
    final wh = recipient != null
        ? withholdingRate(c.jurisdiction, recipient, stake)
        : 0.0;
    final net = gross * (1 - wh);
    acct.cash -= gross;
    holder.cash += net;
    sys.cash += gross - net;
    holder.stats.dividendsReceived += net;
    holder.stats.taxesPaid += gross - net;
    paid += gross;
    final rcId = recipient?.companyId;
    final rc = rcId != null && rcId.isNotEmpty ? w.companies[rcId] : null;
    if (rc != null) {
      if (dividendExempt(rc.jurisdiction, stake)) {
        rc.accruals.exemptDividendIncome += net;
      } else {
        rc.accruals.dividendIncome += net;
      }
    }
  }
  // Remaining (unmodelled dispersed holders) shares are paid out of the
  // company too.
  final modeled = w.accounts.values.fold<double>(
    0,
    (s, a) => s + math.max(0, a.positions[c.equityId]?.qty ?? 0),
  );
  final residual = math.max(0, c.sharesOutstanding - modeled) * dps;
  acct.cash -= residual;
  sys.cash += residual;
  paid += residual;
  if (st != null) st.dividendsPaid = paid;
  emit(
    w,
    'DIVIDEND',
    '${c.name} pays ${jsFixed(dps, 2)}/share (${jsFixed(paid, 0)} total)',
    {'companyId': c.id, 'dps': dps, 'paid': paid},
  );
  return paid;
}
