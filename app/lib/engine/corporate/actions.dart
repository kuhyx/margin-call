// Corporate raiding toolkit. Every control action requires the actor to
// control the company (≥50% directly or through controlled subsidiaries).
//
//  INCORPORATE       - new private company (shell / holding) in any
//                      jurisdiction.
//  SET_DIVIDEND      - set quarterly DPS (or pay a special dividend now).
//  ISSUE_DEBT        - bank loan or listed bond issued by the company.
//  TENDER_OFFER      - offer a premium for shares.
//  STRIP_ASSETS      - sell operating assets for cash at a haircut.
//  LEVERAGED_MERGER  - shell merges into target; target assumes LBO debt.
//  TRANSFER_CASH     - intercompany transfer (taxed per jurisdiction).
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/corporate/actions_part2.dart';
import 'package:margin_call/engine/corporate/company_factory.dart';
import 'package:margin_call/engine/corporate/tax.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/market/orderbook.dart';

export 'package:margin_call/engine/corporate/actions_part2.dart'
    hide requireControl, requireSpender;
export 'package:margin_call/engine/corporate/company_factory.dart'
    show CompanyRecordOpts, createCompanyRecord;

class IncorporateOpts {
  IncorporateOpts({
    required this.ownerAccountId,
    required this.name,
    required this.ticker,
    required this.jurisdiction,
    required this.initialCapital,
    this.kind,
    this.shares,
    this.economyId,
  });

  String ownerAccountId;
  String name;
  String ticker;
  String jurisdiction;
  String? kind;
  double initialCapital;
  double? shares;
  String? economyId;
}

Company incorporate(WorldState w, String actorEntityId, IncorporateOpts o) {
  requireSpender(w, actorEntityId, o.ownerAccountId);
  final owner = getAccount(w, o.ownerAccountId);
  if (owner.cash < o.initialCapital) {
    throw EngineError('NO_CASH', 'Insufficient cash to capitalize the company');
  }
  final tax = transferTaxRate(
    getEntity(w, owner.ownerId).jurisdiction,
    o.jurisdiction,
  );
  final n = newId(w, 'CO');
  final c = createCompanyRecord(
    w,
    CompanyRecordOpts(
      id: n,
      name: o.name,
      ticker: o.ticker,
      kind: o.kind ?? 'SHELL',
      jurisdiction: o.jurisdiction,
      economyId: o.economyId ?? owner.economyId,
      shares: o.shares ?? 1000000,
      cash: 0,
      listed: false,
      createdByPlayer: actorEntityId == w.playerEntityId,
    ),
  );
  final acct = getAccount(w, c.accountId);
  final net = o.initialCapital * (1 - tax);
  owner.cash -= o.initialCapital;
  acct.cash += net;
  w.accounts[w.systemAccountId]!.cash += o.initialCapital - net;
  final eq = w.instruments[c.equityId]! as EquityInstrument
    ..referencePrice = net / c.sharesOutstanding;
  owner.positions[c.equityId] = Position(
    qty: c.sharesOutstanding,
    avgCost: eq.referencePrice,
    realizedPnl: 0,
  );
  final taxNote = tax > 0 ? ' (transfer tax ${jsFixed(tax * 100, 0)}%)' : '';
  emit(
    w,
    'CONTROL_CHANGE',
    '${o.name} incorporated in ${o.jurisdiction} with '
        '${jsFixed(net, 0)} capital$taxNote',
    {'companyId': c.id},
  );
  return c;
}

double setDividend(
  WorldState w,
  String actorEntityId,
  String companyId,
  double dps, [
  bool special = false,
]) {
  final c = requireControl(w, actorEntityId, companyId);
  if (dps < 0) throw EngineError('BAD_DPS', 'Dividend must be ≥ 0');
  if (!special) {
    c.dividendPerShare = dps;
    emit(
      w,
      'DIVIDEND',
      '${c.name} sets quarterly dividend to ${jsFixed(dps, 2)}',
      {'companyId': c.id, 'dps': dps},
    );
    return 0;
  }
  final prev = c.dividendPerShare;
  c.dividendPerShare = dps;
  final paid = payDividends(w, c, null);
  c.accruals.dividendsPaid += paid;
  c.dividendPerShare = prev;
  return paid;
}

class IssueDebtOpts {
  IssueDebtOpts({
    required this.companyId,
    required this.amount,
    required this.form,
    required this.years,
    this.lenderAccountId,
    this.spread,
    this.couponRate,
    this.seniority,
    this.kind,
    this.maxDebtToEbitda,
  });

  String companyId;
  double amount;
  String form;
  double years;
  String? lenderAccountId;
  double? spread;
  double? couponRate;
  String? seniority;
  String? kind;
  double? maxDebtToEbitda;
}

String issueDebt(WorldState w, String actorEntityId, IssueDebtOpts o) {
  final c = requireControl(w, actorEntityId, o.companyId);
  if (o.form == 'LOAN') {
    final lender = o.lenderAccountId ?? _defaultLender(w, c);
    final loan = originateLoan(
      w,
      kind: o.kind ?? 'COMMERCIAL',
      lenderAccountId: lender,
      borrowerAccountId: c.accountId,
      principal: o.amount,
      spread: o.spread ?? 0.03,
      years: o.years,
      seniority: o.seniority ?? 'SENIOR',
      covenants: Covenants(maxDebtToEbitda: o.maxDebtToEbitda),
      economyId: c.economyId,
    );
    emit(
      w,
      'INFO',
      '${c.name} borrows ${jsFixed(o.amount, 0)} '
          '(${o.kind ?? 'COMMERCIAL'} loan, '
          'r_base + ${jsFixed((o.spread ?? 0.03) * 100, 1)}%)',
      {'companyId': c.id},
    );
    return loan.id;
  }
  // Bond issue: sold to the system (dispersed bond investors) at par;
  // listed for trading.
  final id = 'BD:${c.ticker}:${w.tick}';
  const face = 100.0;
  final units = jsRound(o.amount / face);
  final bondYear =
      w.startYear + ((w.tick + o.years * ticksPerYear) / ticksPerYear).floor();
  final bond = BondInstrument(
    id: id,
    symbol:
        '${c.ticker} ${jsFixed((o.couponRate ?? 0.07) * 100, 2)}% $bondYear',
    name: '${c.name} bond',
    economyId: c.economyId,
    tickSize: 0.01,
    multiplier: 1,
    listed: true,
    shortable: true,
    borrowSpread: 0.005,
    maxShortInterest: 0.5,
    shortInterest: 0,
    referencePrice: face,
    halted: false,
    delisted: false,
    issuerCompanyId: c.id,
    issuerAccountId: c.accountId,
    face: face,
    couponRate: o.couponRate ?? 0.07,
    issueTick: w.tick,
    maturityTick: w.tick + jsRound(o.years * ticksPerYear).toInt(),
    unitsOutstanding: units,
    seniority: o.seniority ?? 'SENIOR',
    covenants: Covenants(maxDebtToEbitda: o.maxDebtToEbitda),
    rating: c.rating,
    defaulted: false,
  );
  w.instruments[id] = bond;
  w.books[id] = createBook(id);
  final sys = getAccount(w, w.systemAccountId);
  sys.positions[id] = Position(qty: units, avgCost: face, realizedPnl: 0);
  sys.cash -= units * face;
  getAccount(w, c.accountId).cash += units * face;
  emit(w, 'INFO', '${c.name} issues ${jsStr(units)} bonds (${bond.symbol})', {
    'companyId': c.id,
    'instrumentId': id,
  });
  return id;
}

String _defaultLender(WorldState w, Company c) {
  for (final b in w.companies.values) {
    if (b.kind == 'BANK' &&
        b.status == 'ACTIVE' &&
        b.economyId == c.economyId) {
      return b.accountId;
    }
  }
  return w.systemAccountId;
}
