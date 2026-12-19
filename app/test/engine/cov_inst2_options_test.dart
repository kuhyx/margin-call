import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

const und = 'EQ:ACME';

({InstWorld iw, String dealer}) setup({bool withVol = true}) {
  final iw = instWorld();
  final w = iw.w;
  final dealer = addEntity(
    w,
    id: 'DLR',
    kind: 'AGENT',
    name: 'Dealer',
    economyId: 'US',
    cash: 10000000,
  );
  addAgent(
    w,
    OptionsDeltaHedgerState(
      id: 'dlr',
      name: 'dlr',
      accountId: dealer,
      active: true,
      underlyingIds: [und],
      rebalanceThreshold: 1,
      maxOrderPerTick: 10,
      lastNetDelta: {},
      hedgeVolumeBought: 0,
      hedgeVolumeSold: 0,
    ),
  );
  if (withVol) {
    w.vols[und] = VolState(
      underlyingId: und,
      baseVol: 0.3,
      volPerContract: 0.001,
      maxVol: 0.5,
      halfSpreadVol: 0.02,
      realizedVol: 0.2,
    );
  }
  return (iw: iw, dealer: dealer);
}

void main() {
  test('seriesId and listOptionSeries create each series once', () {
    final w = setup().iw.w;
    expect(seriesId(und, 'CALL', 10, 100), 'OPT:EQ:ACME:C10:100');
    expect(seriesId(und, 'PUT', 10.5, 100), 'OPT:EQ:ACME:P10.5:100');
    final made = listOptionSeries(w, und, [10, 12], [100, 200]);
    expect(made.length, 8);
    expect(w.options.length, 8);
    expect(made.first.multiplier, 100);
    expect(listOptionSeries(w, und, [10, 12], [100, 200]), isEmpty);
    final calls = listOptionSeries(w, und, [14], [100], ['CALL'], 10);
    expect(calls.single.id, 'OPT:EQ:ACME:C14:100');
    expect(calls.single.multiplier, 10);
  });

  test('impliedVolFor: default, base/realized max, OI bump, clamps', () {
    final s = setup(withVol: false);
    final w = s.iw.w;
    expect(impliedVolFor(w, und), 0.3);
    w.vols[und] = VolState(
      underlyingId: und,
      baseVol: 0.3,
      volPerContract: 0.001,
      maxVol: 0.5,
      halfSpreadVol: 0.02,
      realizedVol: 0.4,
    );
    expect(impliedVolFor(w, und), closeTo(0.4, 1e-12));
    final ser = listOptionSeries(w, und, [10], [1000], ['CALL']).single
      ..openInterest = 50;
    expect(impliedVolFor(w, und), closeTo(0.45, 1e-12));
    ser.openInterest = -50; // net short is not a bump
    expect(impliedVolFor(w, und), closeTo(0.4, 1e-12));
    ser.openInterest = 5000; // capped at maxVol
    expect(impliedVolFor(w, und), 0.5);
    ser.expired = true; // expired series ignored
    expect(impliedVolFor(w, und), closeTo(0.4, 1e-12));
    w.vols[und]!
      ..baseVol = 0
      ..realizedVol = 0;
    expect(impliedVolFor(w, und), 0.05);
  });

  test('optionInputs / optionGreeks / quoteOption', () {
    final w = setup().iw.w;
    final ser = listOptionSeries(w, und, [10], [ticksPerYear], ['CALL']).single;
    final inp = optionInputs(w, ser);
    expect(inp.S, 10);
    expect(inp.K, 10);
    expect(inp.T, 1);
    expect(inp.r, 0.04);
    expect(inp.sigma, closeTo(0.3, 1e-12));
    expect(optionInputs(w, ser, 0.5).sigma, 0.5);
    w.tick = 2 * ticksPerYear; // past expiry => T clamps to 0
    expect(optionInputs(w, ser).T, 0);
    w.tick = 0;
    final g = optionGreeks(w, ser);
    expect(g.delta, inInclusiveRange(0.5, 0.8));
    final q = quoteOption(w, ser);
    expect(q.seriesId, ser.id);
    expect(q.iv, closeTo(0.3, 1e-12));
    expect(q.mid, closeTo(g.price, 1e-12));
    expect(q.bid, lessThan(q.mid));
    expect(q.ask, greaterThan(q.mid));
    expect(
      q.ask,
      closeTo(
        blackScholes(
          BsInput(type: 'CALL', S: 10, K: 10, T: 1, r: 0.04, sigma: 0.32),
        ).price,
        1e-12,
      ),
    );
    // no vol state: default half spread of 0.02
    w.vols.clear();
    expect(quoteOption(w, ser).iv, 0.3);
  });

  test('dealerAccountId', () {
    final s = setup();
    expect(dealerAccountId(s.iw.w, und), s.dealer);
    expect(dealerAccountId(s.iw.w, 'EQ:OTHER'), isNull);
  });

  test('tradeOption rejections', () {
    final s = setup();
    final w = s.iw.w;
    expect(
      () => tradeOption(w, s.iw.a, 'nope', 'BUY', 1),
      throwsCode('NO_SERIES'),
    );
    final ser = listOptionSeries(w, und, [10], [1000], ['CALL']).single;
    final other = listOptionSeries(w, 'EQ:BANK', [10], [1000], ['CALL']).single;
    var r = tradeOption(w, s.iw.a, other.id, 'BUY', 1);
    expect(r.reason, 'No options dealer for underlying');
    expect(r.ok, isFalse);
    r = tradeOption(w, s.dealer, ser.id, 'BUY', 1);
    expect(r.reason, 'Dealer cannot trade with itself');
    ser.expiryTick = 0;
    r = tradeOption(w, s.iw.a, ser.id, 'BUY', 1);
    expect(r.reason, 'Series expired');
    ser
      ..expiryTick = 1000
      ..expired = true;
    expect(tradeOption(w, s.iw.a, ser.id, 'BUY', 1).reason, 'Series expired');
    ser.expired = false;
    // cannot afford a single contract
    w.accounts[s.iw.a]!.cash = 1;
    r = tradeOption(w, s.iw.a, ser.id, 'BUY', 5);
    expect(r.reason, 'Insufficient funds');
    expect(r.premiumPerContract, greaterThan(0));
    // naked write without a margin account
    r = tradeOption(w, s.iw.b, ser.id, 'SELL', 3);
    expect(r.ok, isFalse);
    expect(w.accounts[s.iw.b]!.options, isEmpty);
  });

  test('tradeOption buy, partial close, margin write, expiry', () {
    final s = setup();
    final w = s.iw.w;
    final a = w.accounts[s.iw.a]!;
    final dlr = w.accounts[s.dealer]!;
    final ser = listOptionSeries(w, und, [8], [1000], ['CALL']).single;
    final q = quoteOption(w, ser);
    final cash0 = a.cash;
    var r = tradeOption(w, s.iw.a, ser.id, 'BUY', 3.7);
    expect(r.ok, isTrue);
    expect(r.contracts, 3);
    expect(r.premiumPerContract, closeTo(q.ask * 100, 1e-9));
    expect(a.cash, closeTo(cash0 - 3 * q.ask * 100, 1e-6));
    expect(dlr.cash, closeTo(10000000 + 3 * q.ask * 100, 1e-6));
    expect(a.options[ser.id]!.qty, 3);
    expect(dlr.options[ser.id]!.qty, -3);
    expect(ser.openInterest, 3);
    // second buy averages the premium
    tradeOption(w, s.iw.a, ser.id, 'BUY', 1);
    expect(a.options[ser.id]!.qty, 4);
    // unlimited account buys more than cash allows
    final b = w.accounts[s.iw.b]!
      ..unlimited = true
      ..cash = 0;
    r = tradeOption(w, s.iw.b, ser.id, 'BUY', 2);
    expect(r.contracts, 2);
    // closing is capped at holdings when not margin-enabled
    r = tradeOption(w, s.iw.a, ser.id, 'SELL', 10);
    expect(r.contracts, 4);
    expect(a.options.containsKey(ser.id), isFalse);
    // margin-enabled account can write naked
    b.margin.enabled = true;
    r = tradeOption(w, s.iw.b, ser.id, 'SELL', 5);
    expect(r.contracts, 5);
    expect(b.options[ser.id]!.qty, -3);
    expect(ser.openInterest, greaterThanOrEqualTo(0));
    // now expire in the money (mark 10 > strike 8): payoff 200 per contract
    final dq = dlr.options[ser.id]!.qty;
    final cashB = b.cash;
    final cashD = dlr.cash;
    w.tick = 1000;
    final evs = w.events.length;
    expireOptions(w);
    expect(ser.expired, isTrue);
    expect(ser.openInterest, 0);
    expect(b.cash, closeTo(cashB - 3 * 200, 1e-9));
    expect(dlr.cash, closeTo(cashD + dq * 200, 1e-9));
    expect(b.options, isEmpty);
    expect(w.events.length, evs + 1);
    final ev = w.events.last;
    expect(ev.type, 'OPTION_EXPIRY');
    expect(ev.headline, contains('expired in the money'));
    // already expired: second call is a no-op
    final cash2 = b.cash;
    expireOptions(w);
    expect(b.cash, cash2);
  });

  test('expireOptions: out of the money emits no event; future untouched', () {
    final s = setup();
    final w = s.iw.w;
    final otm = listOptionSeries(w, und, [20], [500], ['CALL']).single;
    final later = listOptionSeries(w, und, [5], [900], ['CALL']).single;
    tradeOption(w, s.iw.a, otm.id, 'BUY', 1);
    tradeOption(w, s.iw.a, later.id, 'BUY', 1);
    w.tick = 500;
    final n = w.events.length;
    final cash = w.accounts[s.iw.a]!.cash;
    expireOptions(w);
    expect(otm.expired, isTrue);
    expect(later.expired, isFalse);
    expect(w.events.length, n);
    expect(w.accounts[s.iw.a]!.cash, cash);
    expect(w.accounts[s.iw.a]!.options.keys, [later.id]);
  });

  test('net option delta / gamma of dealer book', () {
    final s = setup();
    final w = s.iw.w;
    final ser = listOptionSeries(w, und, [10], [ticksPerYear], ['CALL']).single;
    final expd = listOptionSeries(w, und, [10], [ticksPerYear], ['PUT']).single;
    tradeOption(w, s.iw.a, ser.id, 'BUY', 2);
    tradeOption(w, s.iw.a, expd.id, 'BUY', 1);
    final g = optionGreeks(w, ser);
    final gp = optionGreeks(w, expd);
    expect(
      netOptionDelta(w, s.dealer, und),
      closeTo(-(2 * 100 * g.delta + 100 * gp.delta), 1e-9),
    );
    expect(
      netOptionGamma(w, s.dealer, und),
      closeTo(-(2 * 100 * g.gamma + 100 * gp.gamma), 1e-9),
    );
    expect(netOptionDelta(w, s.dealer, und), lessThan(0));
    expect(netOptionGamma(w, s.dealer, und), lessThan(0));
    expect(netOptionDelta(w, 'nobody', und), 0);
    expect(netOptionGamma(w, 'nobody', und), 0);
    expect(netOptionDelta(w, s.dealer, 'EQ:BANK'), 0);
    expect(netOptionGamma(w, s.dealer, 'EQ:BANK'), 0);
    // dangling position / expired series are skipped
    w.accounts[s.dealer]!.options['ghost'] = OptionPosition(
      seriesId: 'ghost',
      qty: 5,
      avgPremium: 1,
    );
    expd.expired = true;
    final g2 = optionGreeks(w, ser); // IV no longer counts expd's OI
    expect(
      netOptionDelta(w, s.dealer, und),
      closeTo(-2 * 100 * g2.delta, 1e-9),
    );
    expect(
      netOptionGamma(w, s.dealer, und),
      closeTo(-2 * 100 * g2.gamma, 1e-9),
    );
  });

  test('updateRealizedVols EWMA from candle closes', () {
    final w = setup().iw.w;
    Candle c(double close) => Candle(
      tick: 0,
      open: close,
      high: close,
      low: close,
      close: close,
      volume: 1,
    );
    w.vols['EQ:BANK'] = VolState(
      underlyingId: 'EQ:BANK',
      baseVol: 0.3,
      volPerContract: 0,
      maxVol: 1,
      halfSpreadVol: 0.02,
      realizedVol: 0.2,
    );
    // no candles at all: unchanged
    updateRealizedVols(w);
    expect(w.vols[und]!.realizedVol, 0.2);
    w.candles[und] = [c(10)]; // fewer than 2
    updateRealizedVols(w);
    expect(w.vols[und]!.realizedVol, 0.2);
    w.candles[und] = [c(10), c(0)]; // non-positive close
    updateRealizedVols(w);
    expect(w.vols[und]!.realizedVol, 0.2);
    w.candles[und] = [c(10), c(11)];
    updateRealizedVols(w);
    const r = 0.0953101798043249; // ln(1.1)
    final want = math.sqrt(0.97 * 0.04 + 0.03 * r * r * ticksPerYear);
    expect(w.vols[und]!.realizedVol, closeTo(want, 1e-9));
    expect(w.vols['EQ:BANK']!.realizedVol, 0.2);
  });
}
