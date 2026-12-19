import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/corporate/ownership.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_corp_helpers.dart';

void main() {
  TenderResult tender(WorldState w, Company t, double price, double max) =>
      tenderOffer(
        w,
        w.playerEntityId,
        bidderAccountId: playerAcct(w),
        targetCompanyId: t.id,
        price: price,
        maxShares: max,
      );

  test('guards: foreign bidder account, inactive target', () {
    final w = corpWorld();
    final t = corpCompany(w, 'T');
    final o = corpCompany(w, 'O');
    expectCode(
      () => tenderOffer(
        w,
        w.playerEntityId,
        bidderAccountId: o.accountId,
        targetCompanyId: t.id,
        price: 30,
        maxShares: 10,
      ),
      'NOT_YOUR_ACCOUNT',
    );
    t.status = 'BANKRUPT';
    expectCode(() => tender(w, t, 30, 10), 'INACTIVE');
  });

  test('premium below the reservation range buys nothing', () {
    final w = corpWorld();
    final t = corpCompany(w, 'T');
    final r = tender(w, t, markPrice(w, t.equityId) * 1.1, 1e6);
    expect(r.sharesAcquired, 0);
    expect(r.cost, 0);
    expect(r.controlAchieved, isFalse);
    expect(w.events.last.type, 'TENDER_OFFER');
  });

  test('partial premium, cash cap and sorted holders', () {
    final w = corpWorld();
    final t = corpCompany(w, 'T');
    final zed = addEntity(
      w,
      id: 'ZED',
      kind: 'FUND',
      name: 'Z',
      economyId: 'US',
      cash: 0,
    );
    giveFloatTo(w, t, zed, 0.1);
    final ref = markPrice(w, t.equityId);
    // Premium 50% over ref: (0.5 - 0.15) / 0.45 of the float tenders.
    final price = ref * 1.5;
    final r = tender(w, t, price, 1e6);
    final cap = (10e6 / price).floorToDouble();
    expect(r.sharesAcquired, cap); // limited by the bidder's cash
    expect(r.cost, cap * price);
    expect(r.finalStake, cap / 1e6);
    expect(r.controlAchieved, isFalse);
    // The wanted amount hit zero in the float, so ZED was never asked.
    expect(w.accounts[zed]!.positions[t.equityId]!.qty, 100000);
  });

  test('full premium takes control; agents tender above fair value', () {
    final w = corpWorld();
    final t = corpCompany(w, 'T');
    w.accounts[playerAcct(w)]!.cash = 1e9;
    final ag = addEntity(
      w,
      id: 'AG',
      kind: 'AGENT',
      name: 'Agent',
      economyId: 'US',
      cash: 0,
    );
    giveFloatTo(w, t, ag, 0.1);
    final fv = equityFairValue(w, t);
    final ref = markPrice(w, t.equityId);
    // Below fv * 1.05 the agent refuses; the float (premium 100%) sells.
    final low = tender(w, t, fv * 1.04 > ref * 2 ? fv * 1.04 : ref * 2, 200000);
    expect(low.sharesAcquired, 200000);
    expect(w.accounts[ag]!.positions[t.equityId]!.qty, 100000);
    final price = (fv * 1.1 > ref * 2 ? fv * 1.1 : ref * 2.1);
    final r = tender(w, t, price, 1e6);
    expect(w.accounts[ag]!.positions[t.equityId]!.qty, 0);
    expect(r.controlAchieved, isTrue);
    expect(r.finalStake, greaterThanOrEqualTo(0.5));
    expect(controls(w, w.playerEntityId, t.id), isTrue);
    expect(
      w.events.any(
        (e) =>
            e.type == 'CONTROL_CHANGE' &&
            e.headline.contains('takes control of'),
      ),
      isTrue,
    );
  });
}
