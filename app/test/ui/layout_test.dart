import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/controller.dart';
import 'package:margin_call/ui/free_play.dart';
import 'package:margin_call/ui/order_report.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/tabs/macro_tab.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Widget rows(int n, {double? height, int maxRows = 3}) => MaterialApp(
  home: Scaffold(
    body: Column(
      children: [
        if (height != null)
          SizedBox(
            height: height,
            child: PagedList(
              count: n,
              rowHeight: 50,
              builder: (_, i) => Text('row $i'),
            ),
          )
        else
          PagedList(
            count: n,
            rowHeight: 50,
            maxRows: maxRows,
            builder: (_, i) => Text('row $i'),
          ),
      ],
    ),
  ),
);

void main() {
  testWidgets('PagedList shows what fits and pages through the rest', (
    t,
  ) async {
    await t.pumpWidget(rows(3, height: 200));
    expect(find.text('row 2'), findsOneWidget);
    expect(find.byTooltip('Next page'), findsNothing);
    await t.pumpWidget(rows(7, height: 200));
    // (200 - 40) / 50 = 3 rows per page.
    expect(find.text('1–3 of 7'), findsOneWidget);
    await t.tap(find.byTooltip('Next page'));
    await t.pump();
    expect(find.text('row 3'), findsOneWidget);
    await t.tap(find.byTooltip('Next page'));
    await t.pump();
    expect(find.text('7–7 of 7'), findsOneWidget);
    await t.tap(find.byTooltip('Previous page'));
    await t.pump();
    expect(find.text('4–6 of 7'), findsOneWidget);
  });

  testWidgets('PagedList with no height limit pages by maxRows', (t) async {
    await t.pumpWidget(rows(5, maxRows: 2));
    expect(find.text('1–2 of 5'), findsOneWidget);
    await t.pumpWidget(rows(0));
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('MinScroll scrolls below its minimum height', (t) async {
    Widget app(double h) => MaterialApp(
      home: Center(
        child: SizedBox(
          height: h,
          child: const MinScroll(
            minHeight: 300,
            child: Column(children: [Expanded(child: Text('fill'))]),
          ),
        ),
      ),
    );
    await t.pumpWidget(app(400));
    expect(find.byType(SingleChildScrollView), findsNothing);
    await t.pumpWidget(app(100));
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('ScrollColumn never overflows', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 100,
          child: ScrollColumn(
            children: [for (var i = 0; i < 20; i++) Text('line $i')],
          ),
        ),
      ),
    );
    expect(find.text('line 19'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('free play', () {
    test('every country builds, trades and runs to the end', () {
      expect(freePlayCountry('crash-1929'), isNull);
      for (final c in freeCountries) {
        final sim = SimController()..loadScenario(freePlayId(c.id));
        final s = sim.snapshot!;
        expect(s.scenarioName, 'Free play · ${c.name}');
        expect(s.objectives, isEmpty);
        expect(s.instruments, hasLength(5));
        expect(s.lenders, hasLength(1));
        expect(s.optionables, hasLength(1));
        final inst = s.instruments.last;
        final r = sim.run(
          OrderCommand(
            MarketOrderLoose(instrumentId: inst.id, side: 'BUY', qty: 100),
          ),
        );
        expect(r.ok, isTrue, reason: reportResult('buy', r));
        sim.advance(freePlayTicks);
        expect(sim.snapshot!.done, isTrue);
        expect(sim.snapshot!.player.status, 'ACTIVE');
        sim.dispose();
      }
    });

    testWidgets('Goals view says there are none', (t) async {
      final w = buildFreePlay(freeCountries.first);
      await pumpBody(t, MacroTab(s: makeSnapshot(w, null)));
      await t.tap(find.text('Goals'));
      await t.pump();
      expect(
        find.text('Free play: no milestones, just markets.'),
        findsOneWidget,
      );
    });
  });
}
