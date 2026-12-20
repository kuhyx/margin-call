// The order report and the buy/sell limits in the ticket.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/order_report.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/order_ticket.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

OrderResult _r(String status, double filled, {double rest = 0, String? why}) =>
    OrderResult(
      orderId: 'o',
      status: status,
      filledQty: filled,
      avgPrice: filled > 0 ? 2 : null,
      remainingQty: rest,
      fills: [],
      reason: why,
    );

const _row = InstrumentRow(
  id: 'EQ:X',
  symbol: 'X',
  name: 'X Corp',
  kind: 'EQUITY',
  price: 10,
  change: 0,
  held: 0,
  maxBuy: 50,
);

void main() {
  test('reportResult words every outcome', () {
    expect(reportResult('L', const CommandErr('no', 'X')), 'L failed: no');
    expect(reportResult('L', const CommandOk(null)), 'L: done');
    expect(
      reportResult('L', CommandOk(_r('REJECTED', 0, why: 'broke'))),
      'L rejected: broke',
    );
    expect(
      reportResult('L', CommandOk(_r('STOP_PENDING', 0))),
      'L: stop armed',
    );
    expect(
      reportResult('L', CommandOk(_r('FILLED', 5))),
      'L: filled 5 @ 2.000',
    );
    expect(
      reportResult('L', CommandOk(_r('RESTING', 0, rest: 3))),
      'L: nothing filled, 3 resting in the book',
    );
    expect(
      reportResult('L', CommandOk(_r('CANCELLED', 0, why: 'thin'))),
      'L: nothing filled (thin)',
    );
  });

  test('maxOrderQty follows the risk check; unknown ids give 0', () {
    final w = world('gamma-squeeze-2021');
    final acct = w.accounts[playerAccountId(w)]!;
    final id = snap(w).instruments.first.id;
    expect(maxOrderQty(w, acct, id, 'BUY'), greaterThan(0));
    expect(maxOrderQty(w, acct, id, 'SELL'), greaterThanOrEqualTo(0));
    expect(maxOrderQty(w, acct, 'nope', 'BUY'), 0);
  });

  testWidgets('Max fills the quantity; over the limit sends the max', (
    t,
  ) async {
    final runs = Runs();
    await pumpBody(t, const OrderTicket(inst: _row, run: _noop));
    await t.tap(find.byKey(const ValueKey('max-buy')));
    await t.pump();
    expect(find.widgetWithText(TextField, '50'), findsOneWidget);
    await pumpBody(t, OrderTicket(inst: _row, run: runs.call));
    await typeInto(t, 'Quantity', '80');
    await t.tap(find.text('Buy'));
    await t.pump();
    expect(runs.labels, ['BUY 50 X MARKET']);
    expect(find.textContaining('at most 50'), findsOneWidget);
    // Selling: maxSell is 0 here.
    await typeInto(t, 'Quantity', '5');
    await t.tap(find.text('Sell / Short'));
    await t.pump();
    expect(find.textContaining('cannot sell any'), findsOneWidget);
  });

  testWidgets('a market order is capped by the book; an empty side says so', (
    t,
  ) async {
    const thin = InstrumentRow(
      id: 'EQ:X',
      symbol: 'X',
      name: 'X Corp',
      kind: 'EQUITY',
      price: 10,
      change: 0,
      held: 0,
      maxBuy: 500,
      maxSell: 500,
      askQty: 30,
      bidQty: 0,
    );
    final runs = Runs();
    await pumpBody(t, OrderTicket(inst: thin, run: runs.call));
    expect(find.text('Max 30'), findsOneWidget);
    await typeInto(t, 'Quantity', '100');
    await t.tap(find.text('Buy'));
    await t.pump();
    expect(runs.labels, ['BUY 30 X MARKET']);
    await t.tap(find.text('Sell / Short'));
    await t.pump();
    expect(find.textContaining('Nobody is bidding for X'), findsOneWidget);
    // A limit order may rest in the book: only the risk cap applies.
    await t.tap(find.text('Limit'));
    await t.pump();
    expect(find.text('Max 500'), findsOneWidget);
  });

  test('the snapshot counts the units on each side of the book', () {
    final w = world('crash-1929');
    step(w);
    final rows = {for (final r in snap(w).instruments) r.symbol: r};
    expect(rows['RCA']!.askQty, greaterThan(0));
    expect(rows['RCA']!.bidQty, greaterThan(0));
    expect(rows['BUS']!.askQty, 0);
  });
}

void _noop(Command c, String label) {}
