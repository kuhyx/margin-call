import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/real_estate.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const dtDay = ticksPerDay / ticksPerYear;

PropertyMarket addPm(InstWorld r) {
  final pm = PropertyMarket(
    economyId: 'US',
    priceIndex: 100,
    initialPriceIndex: 100,
    rentalYield: 0.05,
    momentum: 0,
    foreclosureOverhang: 0,
    transactionCost: 0.02,
  );
  r.w.propertyMarkets['US'] = pm;
  return pm;
}

MortgagePool addPool(InstWorld r, {bool subprime = true}) {
  final p = MortgagePool(
    id: 'POOL',
    name: 'Pool One',
    economyId: 'US',
    originalPrincipal: 100000000,
    principal: 100000000,
    variableShare: 0.5,
    fixedRate: 0.07,
    spread: 0.02,
    originationLtv: 0.8,
    originationPriceIndex: 100,
    affordabilityRate: 0.03,
    subprime: subprime,
    recoveryRate: 0.6,
    amortizationRate: 0.02,
    defaultRate: 0,
    cumulativeDefaults: 0,
    cumulativeLosses: 0,
    lastInterest: 0,
    trancheIds: ['MBS:J', 'MBS:S', 'MISSING'],
  );
  r.w.mortgagePools['POOL'] = p;
  return p;
}

MbsInstrument addMbs(
  InstWorld r,
  String id,
  double attach,
  double detach, {
  String rating = 'AAA',
}) {
  final m = MbsInstrument(
    id: id,
    symbol: id,
    name: id,
    economyId: 'US',
    tickSize: 0.01,
    multiplier: 1,
    listed: false,
    shortable: false,
    borrowSpread: 0.01,
    maxShortInterest: 0,
    shortInterest: 0,
    referencePrice: 100,
    halted: false,
    delisted: false,
    poolId: 'POOL',
    attachment: attach,
    detachment: detach,
    unitsOutstanding: 1000,
    faceAtIssue: 10000,
    currentFace: 10000,
    couponSpread: 0.01,
    rating: rating,
    initialRating: rating,
  );
  addInstrument(r.w, m);
  return m;
}

void main() {
  group('property market', () {
    test('index follows valuation pull; owners collect rent', () {
      final r = instWorld();
      final pm = addPm(r);
      final e = r.w.economies['US']!;
      giveUnits(r.w, r.a, 'EQ:ACME', 0, 10);
      r.w.accounts[r.a]!.properties['US'] = 10;
      final cash0 = r.w.accounts[r.a]!.cash;
      stepPropertyMarketDay(r.w, pm, e);
      // no pools: mortgage rate = base + 2%, fundamental = 5/0.06
      expect(e.mortgageRate, closeTo(0.06, 1e-15));
      final fundamental = (0.05 * 100 / 0.06) * 1;
      final annual = 0.25 * (fundamental / 100 - 1);
      expect(pm.priceIndex, closeTo(100 * (1 + annual * dtDay), 1e-12));
      expect(pm.momentum, closeTo(0.04 * annual, 1e-15));
      final rent = 0.05 * 100;
      expect(
        r.w.accounts[r.a]!.cash - cash0,
        closeTo(
          10 * pm.priceIndex * 0.05 * dtDay * 0.6 + 10 * rent * dtDay * 0.4,
          1e-9,
        ),
      );
      expect(r.w.accounts[r.b]!.cash, 1000000);
    });

    test('overhang drags prices and decays; index floored at 5%', () {
      final r = instWorld();
      final pm = addPm(r)
        ..foreclosureOverhang = 50
        ..momentum = -5;
      addPool(r);
      final e = r.w.economies['US']!;
      stepPropertyMarketDay(r.w, pm, e);
      expect(pm.foreclosureOverhang, closeTo(50 * 0.97, 1e-12));
      // annual change clamped at -60%
      expect(pm.priceIndex, closeTo(100 * (1 - 0.6 * dtDay), 1e-12));
      pm.priceIndex = 1;
      stepPropertyMarketDay(r.w, pm, e);
      expect(pm.priceIndex, closeTo(5, 1e-12));
    });

    test('buyProperty pays the transaction cost both ways', () {
      final r = instWorld();
      final pm = addPm(r);
      final acct = r.w.accounts[r.a]!;
      final cost = buyProperty(r.w, r.a, 'US', 10);
      expect(cost, closeTo(10 * 100 * 1.02, 1e-12));
      expect(acct.cash, closeTo(1000000 - 1020, 1e-9));
      expect(acct.properties['US'], 10);
      final proceeds = buyProperty(r.w, r.a, 'US', -4);
      expect(proceeds, closeTo(-4 * 100 * 0.98, 1e-12));
      expect(acct.properties['US'], 6);
      pm.priceIndex = 200;
      buyProperty(r.w, r.a, 'US', -6);
      expect(acct.properties.containsKey('US'), isFalse);
    });

    test('buyProperty rejects unknown market and over-selling', () {
      final r = instWorld();
      expect(() => buyProperty(r.w, r.a, 'US', 1), throwsStateError);
      addPm(r);
      buyProperty(r.w, r.a, 'US', 2);
      expect(() => buyProperty(r.w, r.a, 'US', -3), throwsStateError);
      expect(r.w.accounts[r.a]!.properties['US'], 2);
      expect(() => buyProperty(r.w, 'NOPE', 'US', 1), throwsA(anything));
    });
  });

  group('mortgage pools', () {
    test('payment rate, LTV and default rate formulas', () {
      final r = instWorld();
      final p = addPool(r);
      expect(poolPaymentRate(r.w, p), closeTo(0.5 * 0.06 + 0.5 * 0.07, 1e-15));
      r.w.economies.remove('US');
      expect(poolPaymentRate(r.w, p), closeTo(0.5 * 0.07 + 0.5 * 0.07, 1e-15));
      r.w.economies['US'] = instWorld().w.economies['US']!;
      expect(poolCurrentLtv(r.w, p), closeTo(0.8, 1e-15));
      final pm = addPm(r)..priceIndex = 50;
      expect(poolCurrentLtv(r.w, p), closeTo(1.6, 1e-15));
      p.principal = 50000000;
      expect(poolCurrentLtv(r.w, p), closeTo(0.8, 1e-15));
      expect(pm.priceIndex, 50);
      // stress = 0.065 - 0.03; negative equity 0; gap 0
      p.principal = 100000000;
      pm.priceIndex = 100;
      expect(
        poolDefaultRate(r.w, p),
        closeTo((0.004 + 2.5 * 0.035) * 3, 1e-12),
      );
      p.subprime = false;
      expect(poolDefaultRate(r.w, p), closeTo(0.004 + 2.5 * 0.035, 1e-12));
      r.w.economies['US']!.outputGap = -0.1;
      pm.priceIndex = 50;
      expect(
        poolDefaultRate(r.w, p),
        closeTo(0.004 + 2.5 * 0.035 + 1.2 * 0.6 + 0.6 * 0.1, 1e-12),
      );
      p.subprime = true;
      expect(poolDefaultRate(r.w, p), 0.9);
    });

    test('losses hit the junior tranche; principal pays down holders', () {
      final r = instWorld();
      addPm(r);
      final p = addPool(r);
      final j = addMbs(r, 'MBS:J', 0, 0.1);
      final s = addMbs(r, 'MBS:S', 0.1, 1);
      giveUnits(r.w, r.a, 'MBS:J', 400, 100);
      giveUnits(r.w, r.b, 'MBS:S', 1000, 100);
      final sys = r.w.accounts[r.w.systemAccountId]!;
      final cashA = r.w.accounts[r.a]!.cash;
      final cashB = r.w.accounts[r.b]!.cash;
      final sys0 = sys.cash;
      stepMortgagePoolDay(r.w, p);

      final rate = (0.004 + 2.5 * 0.035) * 3;
      final defaults = 100000000 * rate * dtDay;
      final recov = (0.6 * 1 / 0.8).clamp(0.0, 0.95);
      final loss = defaults * (1 - recov);
      final amort = 100000000 * 0.02 * dtDay;
      expect(p.defaultRate, closeTo(rate, 1e-12));
      expect(p.cumulativeDefaults, closeTo(defaults, 1e-6));
      expect(p.cumulativeLosses, closeTo(loss, 1e-6));
      expect(p.principal, closeTo(100000000 - defaults - amort, 1e-6));
      expect(r.w.counters.mortgageDefaults, closeTo(defaults, 1e-6));
      expect(
        r.w.propertyMarkets['US']!.foreclosureOverhang,
        closeTo(defaults / 100, 1e-6),
      );
      expect(
        r.w.economies['US']!.creditImpulse,
        closeTo(-loss / 1000000 * 0.5, 1e-9),
      );
      // the junior tranche absorbed the loss first, senior only amortizes
      expect(j.currentFace, lessThan(s.currentFace));
      final jLoss = loss / 1000;
      expect(j.currentFace, lessThan(10000 - jLoss + 1e-9));
      final returned = amort + defaults - loss;
      final paidA = r.w.accounts[r.a]!.cash - cashA;
      final paidB = r.w.accounts[r.b]!.cash - cashB;
      final jFace = 10000 - loss / 1000;
      final share = jFace / (jFace + 10000);
      expect(paidA, closeTo(400 * returned * share / 1000, 1e-6));
      expect(paidB, closeTo(1000 * returned * (1 - share) / 1000, 1e-6));
      final paid = paidA + paidB;
      expect(sys0 - sys.cash, closeTo(paid, 1e-6));
      expect(paid, greaterThan(0));
      // default rate > 8% at tick 0 (multiple of 5 days) -> event
      final ev = r.w.events.last;
      expect(ev.type, 'MORTGAGE_DEFAULTS');
      expect(ev.headline, startsWith('Pool One: defaults running at 27.'));
    });

    test('exhausted or tiny pools do nothing; wiped tranches pay nothing', () {
      final r = instWorld();
      final p = addPool(r)..principal = 1;
      stepMortgagePoolDay(r.w, p);
      expect(p.cumulativeDefaults, 0);
      // no property market / economy, no tranches: only principal updates
      final r2 = instWorld();
      final p2 = addPool(r2, subprime: false);
      r2.w.economies.remove('US');
      r2.w.tick = 1;
      stepMortgagePoolDay(r2.w, p2);
      expect(p2.principal, lessThan(100000000));
      expect(r2.w.events.where((e) => e.type == 'MORTGAGE_DEFAULTS'), isEmpty);
      // tranche with no face left: loss consumed, nothing returned
      final r3 = instWorld();
      final p3 = addPool(r3);
      final t = addMbs(r3, 'MBS:J', 0, 1)..currentFace = 0;
      giveUnits(r3.w, r3.a, 'MBS:J', 10, 100);
      final c0 = r3.w.accounts[r3.a]!.cash;
      stepMortgagePoolDay(r3.w, p3);
      expect(t.currentFace, 0);
      expect(r3.w.accounts[r3.a]!.cash, c0);
    });
  });

  group('MBS coupons and ratings', () {
    test('coupons pay (base + spread) * face per tick to holders', () {
      final r = instWorld();
      addPool(r);
      final m = addMbs(r, 'MBS:S', 0.1, 1);
      final dead = addMbs(r, 'MBS:D', 0.1, 1)..currentFace = 0;
      expect(dead.currentFace, 0);
      giveUnits(r.w, r.a, 'MBS:S', 200, 100);
      final acme = r.w.companies['ACME']!;
      giveUnits(r.w, acme.accountId, 'MBS:S', 100, 100);
      final c0 = r.w.accounts[r.a]!.cash;
      final i0 = acme.accruals.interestIncome;
      accrueMbsCoupons(r.w);
      final perUnit = 10000 * (0.04 + 0.01) / ticksPerYear;
      expect(r.w.accounts[r.a]!.cash - c0, closeTo(200 * perUnit, 1e-9));
      expect(acme.accruals.interestIncome - i0, closeTo(100 * perUnit, 1e-9));
      expect(m.currentFace, 10000);
    });

    test('downgrades follow expected loss, at most maxNotches', () {
      final r = instWorld();
      final p = addPool(r);
      final m = addMbs(r, 'MBS:J', 0, 0.1);
      final okay = addMbs(r, 'MBS:S', 0.5, 1);
      p.cumulativeLosses = 50000000; // realized 50% -> junior EL = 100%
      reviewMbsRatings(r.w);
      expect(m.rating, 'BBB'); // AAA -> 3 notches
      expect(okay.rating, 'AAA');
      expect(r.w.counters.ratingDowngrades, 1);
      expect(r.w.events.last.type, 'RATING_CHANGE');
      expect(r.w.events.last.headline, contains('MBS:J downgraded AAA → BBB'));
      reviewMbsRatings(r.w, 10);
      expect(m.rating, 'D');
      // already at the model rating: no further event
      final n = r.w.events.length;
      reviewMbsRatings(r.w);
      expect(r.w.events.length, n);
      // a wiped-out tranche is D regardless of EL
      okay.currentFace = 0;
      reviewMbsRatings(r.w, 10);
      expect(okay.rating, 'D');
    });
  });
}
