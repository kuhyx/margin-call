// Coverage tests: save manager, registry, schema, timeline, run loop.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/save/save_manager.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/scenarios/schema.dart';
import 'package:margin_call/engine/sim/engine.dart';
import 'package:margin_call/engine/sim/timeline.dart';

String _code(void Function() f) {
  try {
    f();
  } on EngineError catch (e) {
    return e.code;
  }
  return 'NONE';
}

Map<String, dynamic> _file(String data) =>
    jsonDecode(data) as Map<String, dynamic>;

void main() {
  group('SaveManager', () {
    test('save / list / load / remove round trip', () {
      final w = getScenario('crash-1929')!.build();
      run(w, 3);
      final mgr = SaveManager();
      final s = mgr.save(w, 'b', 'second');
      expect((s.slot, s.label, s.tick), ('b', 'second', 3));
      expect(s.scenarioName, w.scenarioName);
      mgr.save(w, 'a');
      final l = mgr.list();
      expect(l.map((e) => e.slot).toList(), ['a', 'b']);
      expect(l[1].label, 'second');
      expect(l[0].label, '');
      expect(l[1].tick, 3);
      expect(l[1].savedAt, matches(RegExp(r'^\d{4}-\d\d-\d\dT.*Z$')));
      expect(worldHash(mgr.load('b')), worldHash(w));
      mgr.remove('b');
      expect(_code(() => mgr.load('b')), 'NO_SAVE');
      expect(mgr.list().length, 1);
    });

    test('list skips empty and unreadable slots', () {
      final st = MemoryStorage();
      st.write('empty', '');
      st.write('junk', 'not json');
      st.write('partial', '{"label":"x"}');
      final w = getScenario('crash-1929')!.build();
      final mgr = SaveManager(st);
      mgr.save(w, 'ok');
      expect(mgr.list().map((e) => e.slot).toList(), ['ok']);
      expect(st.read('missing'), isNull);
    });

    test('deserializeWorld rejects bad input with specific codes', () {
      final w = getScenario('crash-1929')!.build();
      final good = serializeWorld(w, 'lbl');
      expect(_file(good)['label'], 'lbl');
      expect(_code(() => deserializeWorld('{oops')), 'CORRUPT_SAVE');
      expect(_code(() => deserializeWorld('[1]')), 'BAD_FORMAT');
      expect(_code(() => deserializeWorld('{"format":"x"}')), 'BAD_FORMAT');
      final f = _file(good);
      f['version'] = 99;
      expect(_code(() => deserializeWorld(jsonEncode(f))), 'BAD_VERSION');
      f['version'] = 'abc';
      expect(_code(() => deserializeWorld(jsonEncode(f))), 'BAD_VERSION');
      final g = _file(good);
      g['checksum'] = 'deadbeef';
      expect(_code(() => deserializeWorld(jsonEncode(g))), 'BAD_CHECKSUM');
      final h = _file(good);
      h['state'] = 5;
      expect(_code(() => deserializeWorld(jsonEncode(h))), 'BAD_CHECKSUM');
    });
  });

  group('registry and schema', () {
    test('getScenario and crisisReached', () {
      expect(getScenario('subprime-2008')!.name, isNotEmpty);
      expect(getScenario('zzz'), isNull);
      final def = getScenario('gamma-squeeze-2021')!;
      final w = def.build();
      final before = crisisReached(w, def);
      expect(before.keys, def.objectives.map((o) => o.id));
      expect(before.values.every((v) => !v), isTrue);
    });

    test('crisisReached reads every counter and rejects unknown ones', () {
      final w = getScenario('crash-1929')!.build();
      final names = [
        'marginCalls',
        'forcedLiquidations',
        'forcedLiquidationNotional',
        'pegSnaps',
        'cdsPayouts',
        'cdsPayoutNotional',
        'bankruptcies',
        'bankRuns',
        'negativePriceTrades',
        'deliveryPenalties',
        'hedgeSharesBought',
        'ratingDowngrades',
        'mortgageDefaults',
      ];
      final c = w.counters;
      c.marginCalls = 1;
      c.mortgageDefaults = 2;
      final def = ScenarioDef(
        id: 'x',
        name: 'x',
        year: 2000,
        description: '',
        durationTicks: 1,
        objectives: [
          for (final n in names)
            ScenarioObjective(id: n, description: n, counter: n, threshold: 0),
        ],
        build: ([seed]) => w,
      );
      final r = crisisReached(w, def);
      expect(r['marginCalls'], isTrue);
      expect(r['mortgageDefaults'], isTrue);
      expect(r['bankRuns'], isFalse);
      def.objectives.add(
        ScenarioObjective(
          id: 'bad',
          description: '',
          counter: 'nope',
          threshold: 0,
        ),
      );
      expect(() => crisisReached(w, def), throwsArgumentError);
    });
  });

  group('timeline actions and run loop', () {
    test('every action type mutates the world', () {
      final w = getScenario('negative-oil-2020')!.build();
      final eco = w.economies.values.first;
      applyTimelineAction(w, DemandShockAction(economyId: eco.id, value: 0.3));
      expect(eco.demandShock, 0.3);
      applyTimelineAction(w, DemandShockAction(economyId: 'none', value: 1));
      applyTimelineAction(
        w,
        SetPolicyAction(economyId: eco.id, mode: 'MANUAL', rate: 0.07),
      );
      expect((eco.policyMode, eco.manualRate), ('MANUAL', 0.07));
      applyTimelineAction(
        w,
        SetPolicyAction(economyId: eco.id, mode: 'TAYLOR'),
      );
      expect((eco.policyMode, eco.manualRate), ('TAYLOR', 0.07));
      applyTimelineAction(w, SetPolicyAction(economyId: 'none', mode: 'X'));
      final cid = w.commodities.keys.first;
      final cm = w.commodities[cid]!;
      applyTimelineAction(
        w,
        CommodityFlowsAction(commodityId: cid, production: 11, consumption: 7),
      );
      expect((cm.productionPerTick, cm.consumptionPerTick), (11, 7));
      applyTimelineAction(w, CommodityFlowsAction(commodityId: cid));
      expect((cm.productionPerTick, cm.consumptionPerTick), (11, 7));
      applyTimelineAction(w, CommodityFlowsAction(commodityId: 'none'));
      final cw = getScenario('crash-1929')!.build();
      final co = cw.companies.values.first;
      final rr = co.revenueRunRate;
      applyTimelineAction(
        cw,
        RevenueShockAction(companyIds: [co.id, 'none'], factor: 0.5),
      );
      expect(co.revenueRunRate, rr * 0.5);
      final acct = w.accounts.values.first;
      applyTimelineAction(
        w,
        MarginTermsAction(accountIds: [acct.id, 'none'], maintenanceRatio: 0.9),
      );
      expect(acct.margin.maintenanceRatio, 0.9);
      final n = w.events.length;
      applyTimelineAction(w, NewsAction(headline: 'Hello'));
      expect(w.events.length, n + 1);
      expect(w.events.last.headline, 'Hello');
    });

    test('hype and property shocks', () {
      final g = getScenario('gamma-squeeze-2021')!.build();
      final mom = g.agents.whereType<MomentumChaserState>().first;
      applyTimelineAction(
        g,
        HypeAction(agentIds: [mom.id, 'other'], value: 0.8),
      );
      expect(mom.hype, 0.8);
      final s = getScenario('subprime-2008')!.build();
      final eco = s.propertyMarkets.keys.first;
      applyTimelineAction(s, PropertyShockAction(economyId: eco, momentum: -1));
      expect(s.propertyMarkets[eco]!.momentum, -1);
      applyTimelineAction(s, PropertyShockAction(economyId: 'no', momentum: 5));
    });

    test('step fires scheduled events once, with and without headline', () {
      final w = getScenario('crash-1929')!.build();
      w.timeline.clear();
      final eco = w.economies.keys.first;
      schedule(w, 1, DemandShockAction(economyId: eco, value: 0.25), 'Shock!');
      schedule(w, 2, DemandShockAction(economyId: eco, value: 0.5));
      schedule(w, 3, DemandShockAction(economyId: eco, value: 0.75), '');
      schedule(w, 500, NewsAction(headline: 'late'));
      expect(w.timeline.first.fired, isFalse);
      step(w);
      expect(w.timeline[0].fired, isTrue);
      expect(w.timeline[1].fired, isFalse);
      final scen = w.events.where((e) => e.type == 'SCENARIO').toList();
      expect(scen.length, 1);
      expect(scen.first.headline, 'Shock!');
      expect(scen.first.severity, 'warn');
      step(w);
      step(w);
      expect(w.timeline.take(3).every((e) => e.fired), isTrue);
      expect(w.timeline.last.fired, isFalse);
      expect(w.events.where((e) => e.type == 'SCENARIO').length, 1);
    });

    test('run stops at duration and calls onTick', () {
      final w = getScenario('crash-1929')!.build();
      w.durationTicks = 4;
      var calls = 0;
      run(w, 10, (_) => calls++);
      expect(w.tick, 4);
      expect(calls, 4);
      run(w, 5, (_) => calls++);
      expect(calls, 4);
      installHooks();
    });
  });
}
