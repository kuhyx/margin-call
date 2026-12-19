// Corporate raiding toolkit, second half: tender offers, asset stripping,
// leveraged mergers, intercompany transfers. Port of corporate/actions.ts.
import 'dart:math' as math;

import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/ownership.dart';
import 'package:margin_call/engine/corporate/tax.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/pricing.dart';

Company requireControl(WorldState w, String actorEntityId, String companyId) {
  final c = getCompany(w, companyId);
  if (c.status != 'ACTIVE') {
    throw EngineError('INACTIVE', '${c.name} is ${c.status}');
  }
  if (!controls(w, actorEntityId, companyId)) {
    throw EngineError('NO_CONTROL', 'You do not control ${c.name} (need ≥50%)');
  }
  return c;
}

/// Resolve an account the actor may spend from (own or controlled company).
void requireSpender(WorldState w, String actorEntityId, String accountId) {
  final a = getAccount(w, accountId);
  if (a.ownerId == actorEntityId) return;
  final ent = w.entities[a.ownerId];
  final cid = ent?.companyId;
  if (cid != null && cid.isNotEmpty && controls(w, actorEntityId, cid)) return;
  throw EngineError('NOT_YOUR_ACCOUNT', 'You cannot act for this account');
}

class TenderResult {
  TenderResult({
    required this.sharesAcquired,
    required this.cost,
    required this.finalStake,
    required this.controlAchieved,
  });

  double sharesAcquired;
  double cost;
  double finalStake;
  bool controlAchieved;
}

/// Tender offer at `price` for up to `maxShares`. The public float tenders when
/// the premium over the (fair, market) reference exceeds its reservation
/// premium, which is spread uniformly across `tenderPremiumRange`. AI funds
/// tender if the price exceeds their believed fair value.
TenderResult tenderOffer(
  WorldState w,
  String actorEntityId, {
  required String bidderAccountId,
  required String targetCompanyId,
  required double price,
  required double maxShares,
}) {
  requireSpender(w, actorEntityId, bidderAccountId);
  final t = getCompany(w, targetCompanyId);
  if (t.status != 'ACTIVE') throw EngineError('INACTIVE', 'Target not active');
  final bidder = getAccount(w, bidderAccountId);
  final eq = w.instruments[t.equityId]!;
  final ref = math.max(markPrice(w, eq.id), 1e-9);
  final premium = price / ref - 1;
  final lo = t.tenderPremiumRange[0];
  final hi = t.tenderPremiumRange[1];
  final tenderFraction = clamp((premium - lo) / math.max(1e-9, hi - lo), 0, 1);
  var wanted = math.min(maxShares, (bidder.cash / price).floorToDouble());
  var acquired = 0.0;
  final holders = w.accounts.values
      .where(
        (a) =>
            a.id != bidder.id &&
            a.ownerId != actorEntityId &&
            (a.positions[eq.id]?.qty ?? 0) > 0,
      )
      .toList();
  stableSort(holders, (a, b) => jsLocaleCompare(a.id, b.id));
  for (final h in holders) {
    if (wanted <= 0) break;
    final held = h.positions[eq.id]!.qty;
    final isAgent = w.entities[h.ownerId]?.kind == 'AGENT';
    final fv = equityFairValue(w, t);
    final willing = h.id == t.publicFloatAccountId || !isAgent
        ? held * tenderFraction
        : price >= fv * 1.05
        ? held
        : 0.0;
    final q = math.min(willing, wanted).floorToDouble();
    if (q <= 0) continue;
    transferUnits(w, eq.id, h.id, bidder.id, q, price);
    acquired += q;
    wanted -= q;
  }
  final finalStake = stakeFraction(w, bidder.ownerId, t.id);
  final control = controls(w, actorEntityId, t.id);
  emit(
    w,
    'TENDER_OFFER',
    '${bidder.name} tender @ ${jsFixed(price, 2)} '
        '(+${jsFixed(premium * 100, 0)}%) for ${t.name}: '
        '${jsFixed(acquired, 0)} shares, '
        'stake ${jsFixed(finalStake * 100, 1)}%',
    {'companyId': t.id, 'acquired': acquired, 'stake': finalStake},
  );
  if (control) {
    emit(
      w,
      'CONTROL_CHANGE',
      '${w.entities[actorEntityId]?.name ?? actorEntityId} '
          'takes control of ${t.name}',
      {'companyId': t.id},
      'warn',
    );
  }
  return TenderResult(
    sharesAcquired: acquired,
    cost: acquired * price,
    finalStake: finalStake,
    controlAchieved: control,
  );
}

double stripAssets(
  WorldState w,
  String actorEntityId,
  String companyId,
  double fraction, [
  double haircut = 0.2,
]) {
  final c = requireControl(w, actorEntityId, companyId);
  final f = clamp(fraction, 0, 1);
  final sold = c.operatingAssets * f;
  final proceeds = sold * (1 - haircut);
  final lostRevenue = c.revenueRunRate * f;
  c
    ..operatingAssets -= sold
    ..revenueRunRate -= lostRevenue;
  getAccount(w, c.accountId).cash += proceeds;
  getAccount(w, w.systemAccountId).cash -= proceeds;
  // Book loss on the haircut.
  c.accruals.otherIncome -= sold - proceeds;
  emit(
    w,
    'INFO',
    '${c.name} strips ${jsFixed(f * 100, 0)}% of operating assets '
        'for ${jsFixed(proceeds, 0)}',
    {'companyId': c.id, 'proceeds': proceeds},
  );
  return proceeds;
}

class MergerResult {
  MergerResult({
    required this.debtTransferred,
    required this.cashTransferred,
    required this.sharesDistributed,
  });

  double debtTransferred;
  double cashTransferred;
  double sharesDistributed;
}

/// Leveraged merger: shell (≥50% owner of target) merges into target.
///  - all shell loans/bonds are assumed by the target (debt push-down);
///  - the shell's other assets move to the target;
///  - target shares held by the shell pass to the shell's own shareholders;
///  - the shell is dissolved.
MergerResult leveragedMerger(
  WorldState w,
  String actorEntityId,
  String shellCompanyId,
  String targetCompanyId,
) {
  final shell = requireControl(w, actorEntityId, shellCompanyId);
  final target = requireControl(w, actorEntityId, targetCompanyId);
  if (shell.id == target.id) {
    throw EngineError('SAME', 'Cannot merge a company into itself');
  }
  final shellAcct = getAccount(w, shell.accountId);
  final targetAcct = getAccount(w, target.accountId);
  final shellStake =
      (shellAcct.positions[target.equityId]?.qty ?? 0) /
      target.sharesOutstanding;
  if (shellStake < 0.5) {
    throw EngineError(
      'NEED_MAJORITY',
      'Shell must directly own ≥50% of the target',
    );
  }
  var debt = 0.0;
  for (final l in w.loans.values) {
    if (l.status == 'ACTIVE' && l.borrowerAccountId == shellAcct.id) {
      l.borrowerAccountId = targetAcct.id;
      debt += l.principal;
    }
  }
  for (final i in w.instruments.values) {
    if (i is BondInstrument &&
        i.issuerAccountId == shellAcct.id &&
        !i.delisted) {
      i
        ..issuerAccountId = targetAcct.id
        ..issuerCompanyId = target.id;
      debt += i.unitsOutstanding * i.face;
    }
  }
  final cash = shellAcct.cash;
  targetAcct.cash += cash;
  shellAcct.cash = 0;
  // Target shares held by the shell → distributed to shell shareholders.
  final targetShares = shellAcct.positions[target.equityId]!.qty;
  final shellEq = w.instruments[shell.equityId]!;
  final owners = w.accounts.values
      .where(
        (a) => a.id != shellAcct.id && (a.positions[shellEq.id]?.qty ?? 0) > 0,
      )
      .toList();
  final avg = shellAcct.positions[target.equityId]!.avgCost;
  shellAcct.positions.remove(target.equityId);
  for (final o in owners) {
    final frac = o.positions[shellEq.id]!.qty / shell.sharesOutstanding;
    final p = o.positions[target.equityId] ??= Position(
      qty: 0,
      avgCost: avg,
      realizedPnl: 0,
    );
    final add = targetShares * frac;
    p.avgCost = (p.avgCost * p.qty + avg * add) / (p.qty + add);
    p.qty += add;
    o.positions.remove(shellEq.id);
  }
  for (final e in shellAcct.positions.entries.toList()) {
    final iid = e.key;
    final p = e.value;
    targetAcct.positions[iid] ??= Position(
      qty: 0,
      avgCost: p.avgCost,
      realizedPnl: 0,
    );
    targetAcct.positions[iid]!.qty += p.qty;
    shellAcct.positions.remove(iid);
  }
  target.taxLossCarryforward += shell.taxLossCarryforward;
  shell.status = 'MERGED';
  shellAcct.status = 'BANKRUPT';
  final eq = w.instruments[shell.equityId];
  if (eq != null) eq.delisted = true;
  emit(
    w,
    'MERGER',
    '${shell.name} merged into ${target.name}: ${jsFixed(debt, 0)} '
        'of LBO debt pushed down onto the target',
    {'shellId': shell.id, 'targetId': target.id, 'debt': debt},
    'warn',
  );
  return MergerResult(
    debtTransferred: debt,
    cashTransferred: cash,
    sharesDistributed: targetShares,
  );
}

/// Intercompany cash transfer (upstream dividend-like). Applies routing taxes.
({double net, double tax}) transferCash(
  WorldState w,
  String actorEntityId,
  String fromAccountId,
  String toAccountId,
  double amount,
) {
  requireSpender(w, actorEntityId, fromAccountId);
  requireSpender(w, actorEntityId, toAccountId);
  final from = getAccount(w, fromAccountId);
  final to = getAccount(w, toAccountId);
  if (amount <= 0 || from.cash < amount) {
    throw EngineError('NO_CASH', 'Insufficient cash');
  }
  final fj = getEntity(w, from.ownerId).jurisdiction;
  final tj = getEntity(w, to.ownerId).jurisdiction;
  final rate = transferTaxRate(fj, tj);
  final tax = amount * rate;
  from.cash -= amount;
  to.cash += amount - tax;
  getAccount(w, w.systemAccountId).cash += tax;
  from.stats.taxesPaid += tax;
  if (tax > 0) {
    emit(
      w,
      'TAX',
      'Punitive ${jsFixed(rate * 100, 0)}% transfer tax on $fj → $tj '
          'transfer: ${jsFixed(tax, 0)}',
      {'tax': tax},
    );
  }
  return (net: amount - tax, tax: tax);
}

double bookValuePerShare(WorldState w, Company c) =>
    companyBookValueFast(w, c) / math.max(1, c.sharesOutstanding);
