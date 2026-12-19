import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/tabs/macro_tab.dart';
import 'package:margin_call/ui/tabs/markets_tab.dart';
import 'package:margin_call/ui/tabs/portfolio_tab.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  group('MarketsTab', () {
    testWidgets('watch list, selected panel, ladder tap -> limit', (t) async {
      final w = world('crash-1929');
      final id0 = snap(w).instruments.first.id;
      dispatch(
        w,
        OrderCommand(
          LimitOrderLoose(instrumentId: id0, side: 'BUY', qty: 5, price: 0.5),
        ),
      );
      final s = snap(w);
      final runs = Runs();
      final selected = <String>[];
      await pumpBody(
        t,
        MarketsTab(s: s, run: runs.call, onSelect: selected.add),
      );
      final first = s.instruments.first;
      expect(find.text('${first.symbol} · ${first.name}'), findsOneWidget);
      await t.tap(find.byKey(ValueKey('watch-${s.instruments.last.id}')));
      expect(selected, [s.instruments.last.id]);
      await t.tap(find.text('Order book'));
      await t.pump();
      expect(find.text('Order ticket'), findsNothing);
      await t.tap(find.byKey(const ValueKey('bid-0.5')));
      await t.pump();
      expect(find.text('Order ticket'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Limit price'), findsOneWidget);
      await t.tap(find.text('Buy'));
      final o = (runs.commands.single as OrderCommand).order;
      expect((o as LimitOrderLoose).price, 0.5);
    });

    testWidgets('holding and change are shown', (t) async {
      final w = world('crash-1929');
      final id = snap(w).instruments.first.id;
      giveUnits(w, playerAccountId(w), id, 25, 1);
      final s = snap(w);
      await pumpBody(t, MarketsTab(s: s, run: Runs().call, onSelect: (_) {}));
      expect(find.textContaining('you hold 25'), findsOneWidget);
    });

    testWidgets('no listed instruments', (t) async {
      final w = world('crash-1929');
      for (final i in w.instruments.values) {
        i.listed = false;
      }
      await pumpBody(
        t,
        MarketsTab(s: snap(w), run: Runs().call, onSelect: (_) {}),
      );
      expect(find.text('No listed instruments.'), findsOneWidget);
    });
  });

  group('PortfolioTab', () {
    testWidgets('empty: no positions, borrow from the bank', (t) async {
      final w = world('crash-1929');
      final s = snap(w);
      final runs = Runs();
      await pumpBody(t, PortfolioTab(s: s, run: runs.call, onSelect: (_) {}));
      expect(find.textContaining('No positions yet'), findsOneWidget);
      await typeInto(t, 'Amount', '0');
      expect(pressedOf(t, 'Borrow'), isNull);
      await typeInto(t, 'Amount', '5000');
      await t.tap(find.text('Borrow'));
      final b = runs.commands.single as BorrowCommand;
      expect(b.lenderAccountId, s.lenders.single.id);
      expect(b.principal, 5000);
      await pickDropdown(t, const ValueKey('lender'), s.lenders.single.name);
    });

    testWidgets('positions close long and short; loans repay', (t) async {
      final w = world('crash-1929');
      final ids = snap(w).instruments.map((i) => i.id).toList();
      final acct = playerAccountId(w);
      giveUnits(w, acct, ids[0], 10, 1);
      giveUnits(w, acct, ids[1], -4, 1);
      dispatch(
        w,
        BorrowCommand(lenderAccountId: snap(w).lenders.single.id, principal: 9),
      );
      w.accounts[acct]!.status = 'LIQUIDATING';
      final s = snap(w);
      final runs = Runs();
      final opened = <String>[];
      await pumpBody(
        t,
        PortfolioTab(s: s, run: runs.call, onSelect: opened.add),
      );
      expect(find.text('LIQUIDATING'), findsOneWidget);
      await t.tap(find.byKey(ValueKey('pos-${ids[0]}')));
      expect(opened, [ids[0]]);
      await t.tap(find.text('Close').first);
      await t.tap(find.text('Close').last);
      final close = [
        for (final c in runs.commands.take(2))
          (c as OrderCommand).order as MarketOrderLoose,
      ];
      expect(close[0].side, 'SELL');
      expect(close[0].qty, 10);
      expect(close[1].side, 'BUY');
      expect(close[1].qty, 4);
      await t.tap(find.text('Repay'));
      expect(
        (runs.commands.last as RepayLoanCommand).loanId,
        s.loans.single.id,
      );
    });

    testWidgets('no bank and no assets', (t) async {
      final w = world('negative-oil-2020');
      w.accounts[playerAccountId(w)]!.cash = 0;
      await pumpBody(
        t,
        PortfolioTab(s: snap(w), run: Runs().call, onSelect: (_) {}),
      );
      expect(find.text('No bank lends in this scenario.'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('MacroTab', () {
    testWidgets('economies, quiet wire, no counters', (t) async {
      final w = world('crash-1929');
      await pumpBody(t, MacroTab(s: snap(w)));
      expect(find.text('Crisis counters'), findsNothing);
      final e = w.economies.values.first;
      expect(find.text('${e.name} · ${e.currency}'), findsOneWidget);
      await t.tap(find.text('News wire'));
      await t.pump();
      expect(find.text('Quiet so far.'), findsOneWidget);
      await t.tap(find.text('Goals'));
      await t.pump();
      expect(find.text('0 of 3 crisis milestones hit.'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(3));
    });

    testWidgets('counters and events of every severity', (t) async {
      final w = world('crash-1929');
      w.counters.marginCalls = 4;
      emit(w, 'A', 'all fine');
      emit(w, 'B', 'careful', null, 'warn');
      emit(w, 'C', 'boom', null, 'critical');
      await pumpBody(t, MacroTab(s: snap(w)));
      expect(find.text('marginCalls: 4'), findsOneWidget);
      await t.tap(find.text('News wire'));
      await t.pump();
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber), findsOneWidget);
      await t.tap(find.text('Goals'));
      await t.pump();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });
  });
}
