import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/ownership.dart';

import 'cov_corp_helpers.dart';

void main() {
  test('classifyStake thresholds', () {
    expect(classifyStake(0.1), 'PASSIVE');
    expect(classifyStake(0.2), 'EQUITY_METHOD');
    expect(classifyStake(0.499), 'EQUITY_METHOD');
    expect(classifyStake(0.5), 'CONTROL');
  });

  // player -60%-> H -30%-> T, player -25%-> T directly.
  ({WorldState w, Company h, Company t, String me}) chain() {
    final w = corpWorld();
    final h = corpCompany(w, 'H');
    final t = corpCompany(w, 'T');
    final me = w.playerEntityId;
    giveFloatTo(w, h, playerAcct(w), 0.6);
    giveFloatTo(w, t, h.accountId, 0.3);
    giveFloatTo(w, t, playerAcct(w), 0.25);
    return (w: w, h: h, t: t, me: me);
  }

  test('ownershipEdges classify, filter and skip treasury / merged', () {
    final s = chain();
    final w = s.w;
    // Treasury stock is ignored.
    giveFloatTo(w, s.t, s.t.accountId, 0.3);
    final edges = ownershipEdges(w);
    final onT = edges.where((e) => e.companyId == s.t.id).toList();
    expect(onT.map((e) => e.classification).toSet(), {
      'EQUITY_METHOD',
      'PASSIVE',
    });
    expect(
      onT.any((e) => e.ownerEntityId == w.accounts[s.t.accountId]!.ownerId),
      isFalse,
    );
    final direct = onT.firstWhere((e) => e.ownerEntityId == s.me);
    expect(direct.fraction, closeTo(0.25, 1e-12));
    expect(direct.shares, 250000);
    // minFraction filter drops the 15% passive float.
    final big = ownershipEdges(w, 0.2).map((e) => e.classification).toSet();
    expect(big, isNot(contains('PASSIVE')));
    expect(big, contains('CONTROL'));
    s.t.status = 'MERGED';
    expect(ownershipEdges(w).where((e) => e.companyId == s.t.id), isEmpty);
    final copy = direct.copy()..shares = 1;
    expect(direct.shares, 250000);
    expect(copy.companyId, direct.companyId);
  });

  test('stakeFraction sums an owner accounts; unknown company is 0', () {
    final s = chain();
    expect(stakeFraction(s.w, s.me, s.t.id), closeTo(0.25, 1e-12));
    expect(stakeFraction(s.w, s.me, 'NOPE'), 0);
    // Negative (short) positions do not count.
    s.w.accounts[playerAcct(s.w)]!.positions[s.t.equityId]!.qty = -5;
    expect(stakeFraction(s.w, s.me, s.t.id), 0);
  });

  test('control is transitive through controlled subsidiaries', () {
    final s = chain();
    final w = s.w;
    expect(controls(w, s.me, s.h.id), isTrue);
    // 25% direct + 30% via H = 55%.
    expect(controls(w, s.me, s.t.id), isTrue);
    expect(controlledCompanies(w, s.me), {s.h.id, s.t.id});
    // Without H's stake the player is short of control.
    w.accounts[s.h.accountId]!.positions[s.t.equityId]!.qty = 0;
    expect(controls(w, s.me, s.t.id), isFalse);
    // Inactive companies are never controlled.
    s.h.status = 'BANKRUPT';
    expect(controls(w, s.me, s.h.id), isFalse);
    expect(entityOfCompany(w, s.h), w.accounts[s.h.accountId]!.ownerId);
  });

  test('actsFor: self, controlled company entity, and strangers', () {
    final s = chain();
    final w = s.w;
    final hEnt = entityOfCompany(w, s.h)!;
    final tEnt = entityOfCompany(w, s.t)!;
    expect(actsFor(w, s.me, s.me), isTrue);
    expect(actsFor(w, s.me, hEnt), isTrue);
    w.accounts[s.h.accountId]!.positions[s.t.equityId]!.qty = 0;
    expect(actsFor(w, s.me, tEnt), isFalse);
    expect(actsFor(w, s.me, 'ENT:PUB:H'), isFalse);
    expect(actsFor(w, s.me, 'missing'), isFalse);
  });

  test('lookThroughFraction multiplies along paths', () {
    final s = chain();
    // 25% direct + 30% of T held by H * 60% of H held by player.
    expect(
      lookThroughFraction(s.w, s.me, s.t.id),
      closeTo(0.25 + 0.3 * 0.6, 1e-12),
    );
    expect(lookThroughFraction(s.w, s.me, s.h.id), closeTo(0.6, 1e-12));
    expect(lookThroughFraction(s.w, s.me, s.t.id, 13), 0);
  });

  test('ownershipGraph lists nodes with control / status flags', () {
    final s = chain();
    final w = s.w;
    s.t.status = 'BANKRUPT';
    final g = ownershipGraph(w);
    final byId = {for (final n in g.nodes) n.id: n};
    final player = byId[s.me]!;
    expect(player.isPlayer, isTrue);
    expect(player.companyId, isNull);
    expect(player.status, 'ACTIVE');
    final hNode = byId[entityOfCompany(w, s.h)!]!;
    expect(hNode.controlledByPlayer, isTrue);
    expect(hNode.isPlayer, isFalse);
    final tNode = byId[entityOfCompany(w, s.t)!]!;
    expect(tNode.status, 'BANKRUPT');
    expect(tNode.controlledByPlayer, isFalse);
    expect(g.edges.any((e) => e.companyId == s.h.id), isTrue);
    // Edges are copies.
    g.edges.first.shares = -1;
    expect(ownershipEdges(w).first.shares, isNot(-1));
    // A company whose record vanished falls back to ACTIVE.
    w.companies.remove(s.t.id);
    final g2 = ownershipGraph(w);
    expect(
      g2.nodes
          .where((n) => n.companyId == s.t.id)
          .every((n) => n.status == 'ACTIVE'),
      isTrue,
    );
  });
}
