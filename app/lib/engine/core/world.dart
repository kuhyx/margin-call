/// World helpers, ported from the TypeScript engine's `core/world.ts`.
library;

import 'package:margin_call/engine/core/types.dart';

/// Credit ratings, best first (TS `RATINGS`).
const List<String> ratings = [
  'AAA',
  'AA',
  'A',
  'BBB',
  'BB',
  'B',
  'CCC',
  'CC',
  'C',
  'D',
];

class EngineError implements Exception {
  EngineError(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'EngineError($code): $message';
}

int nextSeq(WorldState w) => w.seq += 1;

String newId(WorldState w, String prefix) => '$prefix-${nextSeq(w)}';

SimEvent emit(
  WorldState w,
  String type,
  String headline, [
  Map<String, Object?>? data,
  String severity = 'info',
]) {
  final ev = SimEvent(
    seq: nextSeq(w),
    tick: w.tick,
    type: type,
    severity: severity,
    headline: headline,
    data: data ?? {},
  );
  w.events.add(ev);
  if (w.events.length > w.config.maxEvents) {
    w.events.removeRange(0, w.events.length - w.config.maxEvents);
  }
  return ev;
}

T _get<T>(Map<String, T> m, String id, String code, String what) =>
    m[id] ?? (throw EngineError(code, 'Unknown $what $id'));

Account getAccount(WorldState w, String id) =>
    _get(w.accounts, id, 'NO_ACCOUNT', 'account');

Instrument getInstrument(WorldState w, String id) =>
    _get(w.instruments, id, 'NO_INSTRUMENT', 'instrument');

Company getCompany(WorldState w, String id) =>
    _get(w.companies, id, 'NO_COMPANY', 'company');

Economy getEconomy(WorldState w, String id) =>
    _get(w.economies, id, 'NO_ECONOMY', 'economy');

Entity getEntity(WorldState w, String id) =>
    _get(w.entities, id, 'NO_ENTITY', 'entity');

Economy numeraireEconomy(WorldState w) {
  for (final e in w.economies.values) {
    if (e.isNumeraire) return e;
  }
  throw EngineError('NO_NUMERAIRE', 'World has no numeraire economy');
}

Entity? entityOfAccount(WorldState w, String accountId) {
  final acct = w.accounts[accountId];
  return acct == null ? null : w.entities[acct.ownerId];
}

Company? companyOfAccount(WorldState w, String accountId) {
  final cid = entityOfAccount(w, accountId)?.companyId;
  return cid == null || cid.isEmpty ? null : w.companies[cid];
}

AccountStats emptyStats() => AccountStats(
  marginCalls: 0,
  forcedLiquidationQty: 0,
  forcedLiquidationNotional: 0,
  borrowFeesPaid: 0,
  interestPaid: 0,
  interestEarned: 0,
  taxesPaid: 0,
  dividendsReceived: 0,
  realizedGainsYtd: 0,
  deliveryPenaltiesPaid: 0,
  storageFeesPaid: 0,
  cdsPayoutsReceived: 0,
  peakEquity: 0,
);

MarginTerms cashMargin() => MarginTerms(
  enabled: false,
  initialRatio: 1,
  maintenanceRatio: 0,
  creditSpread: 0.03,
  borrowSpread: 0.01,
);

/// Partial margin terms (the TS `Partial<MarginTerms>`): null fields keep
/// the [cashMargin] default. [lenderBankCompanyId] uses [keepLender] as
/// "not given", since null is a real value there.
class MarginPatch {
  const MarginPatch({
    this.enabled,
    this.initialRatio,
    this.maintenanceRatio,
    this.creditSpread,
    this.borrowSpread,
    this.lenderBankCompanyId = keepLender,
  });

  static const String keepLender = '\u0000keep';

  final bool? enabled;
  final double? initialRatio;
  final double? maintenanceRatio;
  final double? creditSpread;
  final double? borrowSpread;
  final String? lenderBankCompanyId;

  MarginPatch merge(MarginPatch o) => MarginPatch(
    enabled: o.enabled ?? enabled,
    initialRatio: o.initialRatio ?? initialRatio,
    maintenanceRatio: o.maintenanceRatio ?? maintenanceRatio,
    creditSpread: o.creditSpread ?? creditSpread,
    borrowSpread: o.borrowSpread ?? borrowSpread,
    lenderBankCompanyId: o.lenderBankCompanyId == keepLender
        ? lenderBankCompanyId
        : o.lenderBankCompanyId,
  );

  MarginTerms applyTo(MarginTerms m) => MarginTerms(
    enabled: enabled ?? m.enabled,
    initialRatio: initialRatio ?? m.initialRatio,
    maintenanceRatio: maintenanceRatio ?? m.maintenanceRatio,
    creditSpread: creditSpread ?? m.creditSpread,
    borrowSpread: borrowSpread ?? m.borrowSpread,
    lenderBankCompanyId: lenderBankCompanyId == keepLender
        ? m.lenderBankCompanyId
        : lenderBankCompanyId,
  );
}

Account createAccount(
  WorldState w, {
  required String id,
  required String ownerId,
  required String name,
  required String economyId,
  required double cash,
  MarginPatch? margin,
  bool unlimited = false,
}) {
  if (w.accounts.containsKey(id)) {
    throw EngineError('DUP_ACCOUNT', 'Account $id exists');
  }
  final acct = Account(
    id: id,
    ownerId: ownerId,
    name: name,
    economyId: economyId,
    cash: cash,
    positions: {},
    options: {},
    storage: {},
    properties: {},
    margin: (margin ?? const MarginPatch()).applyTo(cashMargin()),
    status: 'ACTIVE',
    unlimited: unlimited,
    stats: emptyStats(),
  );
  w.accounts[acct.id] = acct;
  return acct;
}

double positionQty(Account acct, String instrumentId) =>
    acct.positions[instrumentId]?.qty ?? 0;
