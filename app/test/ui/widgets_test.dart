import 'dart:ui' show PictureRecorder;

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:margin_call/ui/widgets/depth_ladder.dart';
import 'package:margin_call/ui/widgets/order_ticket.dart';
import 'package:margin_call/ui/widgets/price_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Candle candle(int t, double close, {double? lo, double? hi}) => Candle(
  tick: t,
  open: close,
  high: hi ?? close + 1,
  low: lo ?? close - 1,
  close: close,
  volume: 1,
);

DepthLevel lvl(double p, double q) => DepthLevel(price: p, qty: q, orders: 1);

const row = InstrumentRow(
  id: 'EQ:X',
  symbol: 'X',
  name: 'X Corp',
  kind: 'EQUITY',
  price: 12.5,
  change: 0,
  held: 0,
  maxBuy: 1e9,
  maxSell: 1e9,
);

void main() {
  testWidgets('common: KvRow, NumField, SizedNum, Panel, Gap', (t) async {
    final c = TextEditingController(text: '1');
    final changed = <String>[];
    await pumpBody(
      t,
      Panel(
        children: [
          SectionTitle('Title ${c.text}'),
          const Hint('hint'),
          const KvRow('k', 'v', color: Color(0xFF123456)),
          NumField(controller: c, label: 'n', onChanged: changed.add),
          Gap(children: [SizedNum(TextEditingController(), 'w')]),
        ],
      ),
    );
    expect(find.text('Title 1'), findsOneWidget);
    expect(find.text('hint'), findsOneWidget);
    expect(
      t.widget<Text>(find.text('v')).style!.color,
      const Color(0xFF123456),
    );
    await typeInto(t, 'n', '42');
    expect(changed, ['42']);
    expect(find.widgetWithText(TextField, 'w'), findsOneWidget);
  });

  group('DepthLadder', () {
    testWidgets('null depth', (t) async {
      await pumpBody(t, DepthLadder(depth: null, onPrice: (_) {}));
      expect(find.text('Empty'), findsOneWidget);
    });

    testWidgets('two-sided book; taps report the level price', (t) async {
      final picked = <double>[];
      await pumpBody(
        t,
        DepthLadder(
          depth: L2Depth(
            instrumentId: 'X',
            bids: [lvl(9.9, 100), lvl(9.8, 50)],
            asks: [lvl(10.1, 200)],
            bestBid: 9.9,
            bestAsk: 10.1,
            spread: 0.2,
            last: 10,
          ),
          onPrice: picked.add,
        ),
      );
      expect(find.text('↔ 0.2000 · Last 10.000'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ask-10.1')));
      await t.tap(find.byKey(const ValueKey('bid-9.8')));
      expect(picked, [10.1, 9.8]);
    });

    testWidgets('one-sided book without a last trade', (t) async {
      await pumpBody(
        t,
        DepthLadder(
          depth: L2Depth(
            instrumentId: 'X',
            bids: [lvl(0.5, 0.5)],
            asks: [],
            bestBid: 0.5,
            bestAsk: null,
            spread: null,
            last: null,
          ),
          onPrice: (_) {},
        ),
      );
      expect(find.text('↔ — · Last —'), findsOneWidget);
    });
  });

  group('PriceChart', () {
    testWidgets('fewer than two candles waits', (t) async {
      await pumpBody(t, PriceChart(candles: [candle(0, 1)]));
      expect(find.text('Waiting…'), findsOneWidget);
    });

    testWidgets('up and down series paint', (t) async {
      for (final closes in [
        [1.0, 2.0, 3.0],
        [3.0, 2.0],
      ]) {
        await pumpBody(
          t,
          PriceChart(
            candles: [for (final (i, c) in closes.indexed) candle(i, c)],
          ),
          dark: true,
        );
        expect(find.byType(CustomPaint), findsWidgets);
      }
    });

    test('flat and zero spans; shouldRepaint', () {
      final rec = PictureRecorder();
      final canvas = Canvas(rec);
      ChartPainter p(List<Candle> c, [Color line = const Color(0xFF000000)]) =>
          ChartPainter(c, line: line, muted: line, grid: line);
      final flat = [candle(0, 5, lo: 5, hi: 5), candle(1, 5, lo: 5, hi: 5)];
      final zero = [candle(0, 0, lo: 0, hi: 0), candle(1, 0, lo: 0, hi: 0)];
      p(flat).paint(canvas, const Size(300, 180));
      p(zero).paint(canvas, const Size(300, 180));
      rec.endRecording();
      expect(p(flat).shouldRepaint(p(flat)), isFalse);
      expect(p(flat).shouldRepaint(p(zero)), isTrue);
      expect(p(flat).shouldRepaint(p(flat, const Color(0xFFFFFFFF))), isTrue);
    });
  });

  group('OrderTicket', () {
    Future<Runs> ticket(WidgetTester t, {double? picked}) async {
      final runs = Runs();
      await pumpBody(
        t,
        OrderTicket(inst: row, run: runs.call, pickedPrice: picked),
      );
      return runs;
    }

    testWidgets('market buy and sell', (t) async {
      final runs = await ticket(t);
      expect(
        find.byWidgetPredicate(
          (w) => w is AppTip && w.word == orderTypes.first.$3,
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Buy'));
      await t.tap(find.text('Short'));
      expect(runs.labels, ['BUY 100 X MARKET', 'SELL 100 X MARKET']);
      final o = (runs.commands.first as OrderCommand).order;
      expect(o, isA<MarketOrderLoose>());
    });

    testWidgets('zero quantity disables the buttons', (t) async {
      await ticket(t);
      await typeInto(t, 'Quantity', '0');
      expect(pressedOf(t, 'Buy'), isNull);
      await typeInto(t, 'Quantity', '5');
      expect(pressedOf(t, 'Buy'), isNotNull);
    });

    testWidgets('limit, stop and iceberg orders', (t) async {
      final runs = await ticket(t);
      await t.tap(find.text('Limit'));
      await t.pump();
      expect(find.widgetWithText(TextField, 'Limit'), findsOneWidget);
      await typeInto(t, 'Limit', '');
      expect(pressedOf(t, 'Buy'), isNull);
      await typeInto(t, 'Limit', '11');
      await t.tap(find.text('Buy'));
      await t.tap(find.text('Stop'));
      await t.pump();
      await typeInto(t, 'Stop', '9');
      await t.tap(find.text('Short'));
      await t.tap(find.text('Iceberg'));
      await t.pump();
      await typeInto(t, 'Visible', '0');
      expect(pressedOf(t, 'Buy'), isNull);
      await typeInto(t, 'Visible', '10');
      await t.tap(find.text('Buy'));
      final orders = [for (final c in runs.commands) (c as OrderCommand).order];
      expect((orders[0] as LimitOrderLoose).price, 11);
      expect((orders[1] as StopLossOrderLoose).stopPrice, 9);
      final ice = orders[2] as IcebergOrderLoose;
      expect(ice.price, 9);
      expect(ice.displaySize, 10);
      expect(runs.labels.last, 'BUY 100 X ICEBERG');
    });

    testWidgets('a picked price switches market to limit', (t) async {
      final runs = Runs();
      Widget build(InstrumentRow inst, double? picked) =>
          OrderTicket(inst: inst, run: runs.call, pickedPrice: picked);
      await pumpBody(t, build(row, null));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: build(row, 12.25))));
      expect(find.widgetWithText(TextField, 'Limit'), findsOneWidget);
      expect(find.text('12.25'), findsOneWidget);
      // Same pick again: no change. Stop stays stop on a new pick.
      await t.tap(find.text('Stop'));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: build(row, 12.25))));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: build(row, 13))));
      expect(find.widgetWithText(TextField, 'Stop'), findsOneWidget);
      expect(find.text('13'), findsOneWidget);
      // A different instrument resets the price to its mark.
      const other = InstrumentRow(
        id: 'EQ:Y',
        symbol: 'Y',
        name: 'Y',
        kind: 'EQUITY',
        price: 3,
        change: 0,
        held: 0,
        maxBuy: 1e9,
        maxSell: 1e9,
      );
      await t.pumpWidget(MaterialApp(home: Scaffold(body: build(other, 13))));
      expect(find.text('3.000'), findsOneWidget);
    });
  });
}
