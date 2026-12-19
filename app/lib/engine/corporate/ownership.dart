/// Ownership DAG. Nodes are entities (player, companies, funds); edges are
/// common-equity stakes. Classification per edge:
///   < 20%       PASSIVE        (fair value, dividends only)
///   20 – 49.9%  EQUITY_METHOD  (share of investee net income)
///   ≥ 50%       CONTROL        (consolidated; unlocks corporate actions)
/// Control is transitive: X controls C if X plus entities X controls hold
/// ≥ 50%.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';

/// 'PASSIVE' | 'EQUITY_METHOD' | 'CONTROL' (TS `StakeClass`).
typedef StakeClass = String;

class OwnershipEdge {
  OwnershipEdge({
    required this.ownerEntityId,
    required this.companyId,
    required this.shares,
    required this.fraction,
    required this.classification,
  });

  String ownerEntityId;
  String companyId;
  double shares;
  double fraction;
  StakeClass classification;

  OwnershipEdge copy() => OwnershipEdge(
    ownerEntityId: ownerEntityId,
    companyId: companyId,
    shares: shares,
    fraction: fraction,
    classification: classification,
  );
}

bool _truthy(String? s) => s != null && s.isNotEmpty;

StakeClass classifyStake(double f) =>
    f >= 0.5 ? 'CONTROL' : (f >= 0.2 ? 'EQUITY_METHOD' : 'PASSIVE');

List<OwnershipEdge> ownershipEdges(WorldState w, [double minFraction = 0.005]) {
  final edges = <OwnershipEdge>[];
  for (final c in w.companies.values) {
    if (c.status == 'MERGED') continue;
    for (final acct in w.accounts.values) {
      final q = acct.positions[c.equityId]?.qty ?? 0;
      if (q <= 0) continue;
      if (acct.id == c.accountId) continue; // treasury stock
      final fraction = q / math.max(1.0, c.sharesOutstanding);
      if (fraction < minFraction) continue;
      edges.add(
        OwnershipEdge(
          ownerEntityId: acct.ownerId,
          companyId: c.id,
          shares: q,
          fraction: fraction,
          classification: classifyStake(fraction),
        ),
      );
    }
  }
  return edges;
}

double stakeFraction(WorldState w, String ownerEntityId, String companyId) {
  final c = w.companies[companyId];
  if (c == null) return 0;
  var q = 0.0;
  for (final a in w.accounts.values) {
    if (a.ownerId == ownerEntityId) {
      q += math.max(0.0, a.positions[c.equityId]?.qty ?? 0);
    }
  }
  return q / math.max(1.0, c.sharesOutstanding);
}

/// Entity ids of every company controlled (directly or transitively) by
/// `rootEntityId`.
Set<String> controlledCompanies(WorldState w, String rootEntityId) {
  final controllers = <String>{rootEntityId};
  final controlled = <String>{};
  final edges = ownershipEdges(w, 0);
  var changed = true;
  while (changed) {
    changed = false;
    for (final c in w.companies.values) {
      if (controlled.contains(c.id) || c.status != 'ACTIVE') continue;
      var f = 0.0;
      for (final e in edges) {
        if (e.companyId == c.id && controllers.contains(e.ownerEntityId)) {
          f += e.fraction;
        }
      }
      if (f >= 0.5 - 1e-9) {
        controlled.add(c.id);
        final ent = entityOfCompany(w, c);
        if (_truthy(ent)) controllers.add(ent!);
        changed = true;
      }
    }
  }
  return controlled;
}

String? entityOfCompany(WorldState w, Company c) =>
    w.accounts[c.accountId]?.ownerId;

bool controls(WorldState w, String rootEntityId, String companyId) =>
    controlledCompanies(w, rootEntityId).contains(companyId);

/// Does `actorEntityId` act for `entityId` (itself, or a company it
/// controls)?
bool actsFor(WorldState w, String actorEntityId, String entityId) {
  if (actorEntityId == entityId) return true;
  final companyId = w.entities[entityId]?.companyId;
  return _truthy(companyId) && controls(w, actorEntityId, companyId!);
}

/// Look-through economic ownership of `companyId` by `rootEntityId` (product
/// along all paths).
double lookThroughFraction(
  WorldState w,
  String rootEntityId,
  String companyId, [
  int depth = 0,
]) {
  if (depth > 12) return 0;
  final edges = ownershipEdges(
    w,
    0,
  ).where((e) => e.companyId == companyId).toList();
  var f = 0.0;
  for (final e in edges) {
    if (e.ownerEntityId == rootEntityId) {
      f += e.fraction;
    } else {
      final ownerCompanyId = w.entities[e.ownerEntityId]?.companyId;
      if (_truthy(ownerCompanyId)) {
        f +=
            e.fraction *
            lookThroughFraction(w, rootEntityId, ownerCompanyId!, depth + 1);
      }
    }
  }
  return f;
}

class DagNode {
  DagNode({
    required this.id,
    required this.label,
    required this.kind,
    required this.jurisdiction,
    required this.companyId,
    required this.controlledByPlayer,
    required this.isPlayer,
    required this.status,
  });

  String id;
  String label;
  String kind;
  String jurisdiction;
  String? companyId;
  bool controlledByPlayer;
  bool isPlayer;
  String status;
}

class OwnershipGraph {
  OwnershipGraph({required this.nodes, required this.edges});

  List<DagNode> nodes;
  List<OwnershipEdge> edges;
}

OwnershipGraph ownershipGraph(WorldState w, [double minFraction = 0.01]) {
  final edges = ownershipEdges(w, minFraction);
  final controlled = controlledCompanies(w, w.playerEntityId);
  final ids = <String>{};
  for (final e in edges) {
    ids.add(e.ownerEntityId);
    final c = w.companies[e.companyId];
    final ent = c != null ? entityOfCompany(w, c) : null;
    if (_truthy(ent)) ids.add(ent!);
  }
  for (final c in w.companies.values) {
    final ent = entityOfCompany(w, c);
    if (_truthy(ent)) ids.add(ent!);
  }
  ids.add(w.playerEntityId);
  final nodes = <DagNode>[];
  for (final id in ids) {
    final ent = w.entities[id];
    if (ent == null) continue;
    final cid = ent.companyId;
    nodes.add(
      DagNode(
        id: id,
        label: ent.name,
        kind: ent.kind,
        jurisdiction: ent.jurisdiction,
        companyId: cid,
        controlledByPlayer: _truthy(cid) && controlled.contains(cid),
        isPlayer: id == w.playerEntityId,
        status: _truthy(cid)
            ? (w.companies[cid]?.status ?? 'ACTIVE')
            : 'ACTIVE',
      ),
    );
  }
  // Edges point owner-entity → company-entity for rendering.
  return OwnershipGraph(
    nodes: nodes,
    edges: edges.map((e) => e.copy()).toList(),
  );
}
