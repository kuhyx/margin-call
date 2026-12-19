import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/macro/fx.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/sim/engine.dart' show installHooks;

import 'cov_inst_world.dart';

const cb = 'ACC:CB:EU';
const eur = 'FX:EUR';

List<RestingOrder> cbOrders(WorldState w, [String id = cb]) => [
  for (final l in [...w.books[eur]!.bids, ...w.books[eur]!.asks])
    for (final o in l.orders)
      if (o.accountId == id) o,
];

RestingOrder resting(String side, String tag, [String acct = cb]) =>
    RestingOrder(
      id: 'O1',
      accountId: acct,
      instrumentId: eur,
      side: side,
      type: 'LIMIT',
      price: 1,
      qty: 10,
      visibleQty: 10,
      displaySize: 10,
      originalQty: 10,
      filledQty: 0,
      seq: 1,
      tick: 0,
      tag: tag,
    );

void main() {
  test('fxEconomies lists only economies with an fx block', () {
    final w = instWorld().w;
    expect(fxEconomies(w).map((e) => e.id), ['EU']);
  });

  test('syncReserves mirrors the CB account cash', () {
    final w = instWorld().w;
    final eu = w.economies['EU']!;
    w.accounts[cb]!.cash = 123456;
    syncReserves(w, eu);
    expect(eu.fx!.reserves, 123456);
    syncReserves(w, w.economies['US']!); // no fx: no-op, no lookup
  });

  group('runFxDesk', () {
    test('no fx block / no book: nothing happens', () {
      final r = instWorld();
      runFxDesk(r.w, r.w.economies['US']!);
      r.w.books.remove(eur);
      r.w.accounts[cb]!.cash = 5;
      runFxDesk(r.w, r.w.economies['EU']!);
      expect(r.w.economies['EU']!.fx!.reserves, 1000000); // not synced
    });

    test('PEGGED: iceberg bid at the floor, refreshed not duplicated', () {
      final r = instWorld();
      final w = r.w;
      final eu = w.economies['EU']!;
      runFxDesk(w, eu);
      runFxDesk(w, eu);
      final orders = cbOrders(w);
      // Only the bid rests: the CB account cannot short its own currency.
      expect(orders.length, 1);
      final bid = orders.single;
      expect(bid.side, 'BUY');
      expect(bid.tag, 'PEG_DEFENSE');
      expect(bid.price, closeTo(1.078, 1e-12));
      expect(bid.qty, closeTo(1000000 / 1.078, 1e-6));
      expect(bid.visibleQty, closeTo(10000 / 1.078, 1e-6));
    });

    test('PEGGED with exhausted reserves snaps the peg', () {
      final r = instWorld();
      final w = r.w;
      final eu = w.economies['EU']!;
      runFxDesk(w, eu);
      expect(cbOrders(w), isNotEmpty);
      w.accounts[cb]!.cash = 1; // <= 1e-6 + floor price
      runFxDesk(w, eu);
      expect(eu.fx!.regime, 'FREE_FLOATING');
      expect(eu.fx!.snapped, isTrue);
      expect(cbOrders(w), isEmpty);
      expect(w.counters.pegSnaps, 1);
    });

    test('FREE_FLOATING pulls every CB order', () {
      final r = instWorld();
      final w = r.w;
      final eu = w.economies['EU']!;
      runFxDesk(w, eu);
      eu.fx!.regime = 'FREE_FLOATING';
      runFxDesk(w, eu);
      expect(cbOrders(w), isEmpty);
      expect(w.counters.pegSnaps, 0);
    });

    test('CURRENCY_BOARD bids its whole reserve at parity', () {
      final r = instWorld(regime: 'CURRENCY_BOARD');
      final w = r.w;
      final eu = w.economies['EU']!;
      runFxDesk(w, eu);
      final bid = cbOrders(w).single;
      expect(bid.tag, 'CURRENCY_BOARD');
      expect(bid.price, closeTo(1.1, 1e-12));
      expect(bid.qty, closeTo(1000000 / 1.1, 1e-6));
      expect(bid.visibleQty, bid.qty); // clip == full reserve
      // Reserves gone: no bid at all (and board never snaps).
      w.accounts[cb]!.cash = 0;
      runFxDesk(w, eu);
      expect(cbOrders(w), isEmpty);
      expect(eu.fx!.regime, 'CURRENCY_BOARD');
      w.accounts[cb]!.cash = -50; // negative reserves floor at zero
      runFxDesk(w, eu);
      expect(cbOrders(w), isEmpty);
    });
  });

  test('snapPeg: floats the currency once, with event and counter', () {
    final r = instWorld();
    final w = r.w;
    final eu = w.economies['EU']!..policyMode = 'PEG_DEFENSE';
    w.tick = 42;
    snapPeg(w, eu);
    expect(eu.fx!.regime, 'FREE_FLOATING');
    expect(eu.fx!.snapped, isTrue);
    expect(eu.fx!.snapTick, 42);
    expect(eu.policyMode, 'TAYLOR');
    final ev = w.events.single;
    expect(ev.type, 'PEG_SNAP');
    expect(ev.severity, 'critical');
    expect(ev.headline, contains('EUR PEG BROKEN — reserves exhausted'));
    expect(ev.headline, contains('(1000000 left)'));
    snapPeg(w, eu); // already snapped
    expect(w.counters.pegSnaps, 1);
    expect(w.events.length, 1);
    snapPeg(w, w.economies['US']!); // no fx
    expect(w.counters.pegSnaps, 1);
    // Without a book the snap still goes through.
    final r2 = instWorld();
    r2.w.books.remove(eur);
    snapPeg(r2.w, r2.w.economies['EU']!);
    expect(r2.w.economies['EU']!.fx!.snapped, isTrue);
  });

  test('cbCanFill guards CB defense orders by what the CB can pay', () {
    final w = instWorld().w;
    final cbAcct = w.accounts[cb]!;
    // Ordinary orders are unrestricted.
    expect(cbCanFill(w, resting('BUY', 'PLAYER'), 7, 1), 7);
    // Bids are limited by cash / price.
    cbAcct.cash = 50;
    expect(cbCanFill(w, resting('BUY', 'PEG_DEFENSE'), 100, 2), 25);
    expect(cbCanFill(w, resting('BUY', 'CURRENCY_BOARD'), 10, 2), 10);
    expect(cbCanFill(w, resting('BUY', 'PEG_DEFENSE'), 10, 0), 0);
    expect(cbCanFill(w, resting('BUY', 'PEG_DEFENSE', 'ACC:NOPE'), 10, 1), 0);
    cbAcct.cash = -5;
    expect(cbCanFill(w, resting('BUY', 'PEG_DEFENSE'), 10, 1), 0);
    // Asks: the pegged CB can sell; once floating its ask stops filling.
    expect(cbCanFill(w, resting('SELL', 'PEG_DEFENSE'), 10, 1), 10);
    expect(cbCanFill(w, resting('SELL', 'PEG_DEFENSE', 'ACC:A'), 10, 1), 10);
    expect(cbCanFill(w, resting('SELL', 'CURRENCY_BOARD'), 10, 1), 10);
    w.economies['EU']!.fx!.regime = 'FREE_FLOATING';
    expect(cbCanFill(w, resting('SELL', 'PEG_DEFENSE'), 10, 1), 0);
    expect(cbCanFill(w, resting('SELL', 'CURRENCY_BOARD'), 10, 1), 10);
  });

  test('onFxFill tracks M0 and reserves; real fills hit the hook', () {
    final r = instWorld();
    final w = r.w;
    final eu = w.economies['EU']!;
    final fx = eu.fx!;
    w.accounts[cb]!.cash = 777;
    onFxFill(w, eur, cb, 'ACC:A', 100); // CB buys its currency back
    expect(fx.m0Supply, 499900);
    expect(fx.reserves, 777);
    onFxFill(w, eur, 'ACC:A', cb, 250); // CB prints
    expect(fx.m0Supply, 500150);
    onFxFill(w, eur, cb, 'ACC:A', 1000000000); // M0 never goes negative
    expect(fx.m0Supply, 0);
    onFxFill(w, 'FX:OTHER', cb, 'ACC:A', 5);
    expect(fx.m0Supply, 0);
    // End to end: A sells EUR into the CB's standing bid.
    installHooks();
    fx.m0Supply = 500000;
    w.accounts[cb]!.cash = 1000000;
    runFxDesk(w, eu);
    giveUnits(w, r.a, eur, 1000, 1.1);
    final res = submitOrder(
      w,
      LimitOrderRequest(
        accountId: r.a,
        instrumentId: eur,
        side: 'SELL',
        qty: 1000,
        price: 1,
      ),
    );
    expect(res.filledQty, 1000);
    expect(fx.m0Supply, closeTo(499000, 1e-9));
    expect(fx.reserves, closeTo(1000000 - 1000 * 1.078, 1e-6));
    expect(w.accounts[cb]!.cash, fx.reserves);
  });

  test('backingRatio = reserves / (M0 x peg)', () {
    final fx = instWorld().w.economies['EU']!.fx!;
    expect(backingRatio(fx), closeTo(1000000 / (500000 * 1.1), 1e-12));
    fx.m0Supply = 0;
    expect(backingRatio(fx), double.infinity);
  });
}
