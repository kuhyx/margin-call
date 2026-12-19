import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/tabs/corporate_tab.dart';
import 'package:margin_call/ui/tabs/options_tab.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// crash-1929 with the player owning a controlling stake in [id].
WorldState controlled(String id) {
  final w = world('crash-1929');
  final c = w.companies[id]!;
  giveUnits(w, playerAccountId(w), c.equityId, c.sharesOutstanding * 0.9, 1);
  return w;
}

void main() {
  group('CorporateTab', () {
    testWidgets('tender offer for an uncontrolled company', (t) async {
      final w = world('crash-1929');
      final runs = Runs();
      await pumpBody(t, CorporateTab(s: snap(w), run: runs.call));
      expect(find.text('Tender offer'), findsNothing);
      await t.tap(find.byKey(const ValueKey('co-RCA')));
      await t.pump();
      await typeInto(t, 'Price / share', '50');
      await typeInto(t, 'Max shares', '1000');
      await t.tap(find.text('Launch'));
      final c = runs.commands.single as TenderOfferCommand;
      expect(c.targetCompanyId, 'RCA');
      expect(c.price, 50);
      expect(c.maxShares, 1000);
      expect(find.text('Dividend'), findsNothing);
    });

    testWidgets('controlled company: every action', (t) async {
      final w = controlled('RCA');
      w.companies['USS']!.status = 'BANKRUPT';
      final s = snap(w);
      expect(s.companies.firstWhere((c) => c.id == 'RCA').controlled, isTrue);
      final runs = Runs();
      await pumpBody(t, CorporateTab(s: s, run: runs.call));
      expect(find.textContaining('controlled · your stake'), findsOneWidget);
      expect(find.textContaining('BANKRUPT'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('co-RCA')));
      await t.pump();
      expect(find.text('Tender offer'), findsNothing);
      await typeInto(t, 'Per share', 'x'); // unparsable -> 0
      await t.tap(find.text('Set'));
      await typeInto(t, 'Per share', '0.5');
      await t.tap(find.text('Pay special'));
      await t.tap(find.text('Debt'));
      await t.pump();
      await t.tap(find.text('5y bond'));
      await t.tap(find.text('LBO loan'));
      await t.tap(find.text('Strip'));
      await t.pump();
      await typeInto(t, 'Fraction 0–1', '0.4');
      await t.tap(find.text('Sell off'));
      await t.tap(find.text('Merger'));
      await t.pump();
      await pickDropdown(t, const ValueKey('merger-target'), 'BUS');
      await t.tap(find.text('Merge'));
      final c = runs.commands;
      expect((c[0] as SetDividendCommand).dps, 0);
      expect((c[1] as SetDividendCommand).special, isTrue);
      expect((c[1] as SetDividendCommand).dps, 0.5);
      expect((c[2] as IssueDebtCommand).form, 'BOND');
      expect((c[3] as IssueDebtCommand).kind, 'LBO');
      expect((c[4] as StripAssetsCommand).fraction, 0.4);
      final m = c[5] as LeveragedMergerCommand;
      expect(m.shellCompanyId, 'RCA');
      expect(m.targetCompanyId, w.companies['BUS']!.id);
    });

    testWidgets('no merger target when nothing else is active', (t) async {
      final w = controlled('RCA');
      for (final id in ['BUS', 'USS']) {
        w.companies[id]!.status = 'BANKRUPT';
      }
      await pumpBody(t, CorporateTab(s: snap(w), run: Runs().call));
      await t.tap(find.byKey(const ValueKey('co-RCA')));
      await t.pump();
      expect(find.text('Strip'), findsOneWidget);
      expect(find.text('Merger'), findsNothing);
      expect(find.text('Incorporate a company'), findsNothing);
      await t.tap(find.byKey(const ValueKey('co-new')));
      await t.pump();
      expect(find.text('Incorporate a company'), findsOneWidget);
    });

    testWidgets('incorporate a holding company', (t) async {
      final runs = Runs();
      await pumpBody(
        t,
        CorporateTab(s: snap(world('negative-oil-2020')), run: runs.call),
      );
      await typeInto(t, 'Name', ' Shell Co ');
      await typeInto(t, 'Ticker', 'shl');
      await typeInto(t, 'Initial capital', '');
      await pickDropdown(t, const ValueKey('jurisdiction'), 'Offshore haven');
      await t.tap(find.text('Incorporate'));
      final c = runs.commands.single as IncorporateCommand;
      expect(c.name, 'Shell Co');
      expect(c.ticker, 'SHL');
      expect(c.jurisdiction, 'OFFSHORE_HAVEN');
      expect(c.kind, 'HOLDING');
      expect(c.initialCapital, 0);
      expect(runs.labels.single, 'Incorporate SHL');
    });
  });

  group('OptionsTab', () {
    testWidgets('no dealer', (t) async {
      await pumpBody(
        t,
        OptionsTab(s: snap(world('crash-1929')), run: Runs().call),
      );
      expect(find.text('No options dealer in this scenario.'), findsOneWidget);
    });

    testWidgets('new series: strike, expiry, buy and write', (t) async {
      final w = world('gamma-squeeze-2021');
      final s = snap(w);
      final u = s.optionables.single;
      final runs = Runs();
      await pumpBody(t, OptionsTab(s: s, run: runs.call));
      expect(find.text('No series open yet. Open one above.'), findsOneWidget);
      await typeInto(t, '× spot', '0');
      expect(find.text('K=1'), findsOneWidget);
      await typeInto(t, '× spot', 'x'); // unparsable -> 1x spot
      await typeInto(t, 'Days', '');
      await t.tap(find.text('Put'));
      await t.pump();
      await pickDropdown(t, const ValueKey('underlying'), u.name);
      await t.tap(find.text('Buy'));
      await typeInto(t, 'Days', '2');
      await t.tap(find.text('Write'));
      final a = runs.commands[0] as TradeOptionCommand;
      final b = runs.commands[1] as TradeOptionCommand;
      expect(a.optionType, 'PUT');
      expect(a.side, 'BUY');
      expect(a.strike, u.price.round().clamp(1, double.infinity).toDouble());
      expect(a.expiryTick, s.tick + 8);
      expect(a.contracts, 10);
      expect(b.side, 'SELL');
      expect(b.expiryTick, s.tick + 16);
      await typeInto(t, 'Contracts', '0');
      expect(pressedOf(t, 'Buy'), isNull);
    });

    testWidgets('chain rows sorted; row buy/write; held', (t) async {
      final w = world('gamma-squeeze-2021');
      TradeOptionCommand trade(String type, double k, int exp) =>
          TradeOptionCommand(
            underlyingId: 'EQ:GME',
            optionType: type,
            strike: k,
            expiryTick: exp,
            side: 'BUY',
            contracts: 1,
          );
      for (final c in [
        trade('PUT', 20, 40),
        trade('CALL', 20, 40),
        trade('CALL', 10, 40),
        trade('CALL', 10, 16),
      ]) {
        expect(dispatch(w, c).ok, isTrue);
      }
      w.tick = 30;
      final s = snap(w);
      final runs = Runs();
      await pumpBody(t, OptionsTab(s: s, run: runs.call));
      final titles = t
          .widgetList<ListTile>(find.byType(ListTile))
          .map((l) => (l.title! as Text).data)
          .toList();
      expect(titles, [
        'GME CALL 10 · exp 0d',
        'GME CALL 10 · exp 2d',
        'GME CALL 20 · exp 2d',
        'GME PUT 20 · exp 2d',
      ]);
      expect(find.textContaining('held 1'), findsNWidgets(4));
      final row = find.byType(ListTile).last;
      await t.tap(find.descendant(of: row, matching: find.text('Buy')));
      await t.tap(find.descendant(of: row, matching: find.text('Write')));
      expect(runs.labels, ['BUY 10 EQ:GME PUT 20', 'SELL 10 EQ:GME PUT 20']);
      expect(snap(w).options, hasLength(4));
    });
  });
}
