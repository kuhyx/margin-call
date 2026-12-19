/// Options chains: dealer-quoted (OTC-style RFQ against the options market
/// maker), Black-Scholes priced with a demand-driven implied-vol surface, cash
/// settled at expiry. The dealer's resulting short-gamma book is what the
/// OptionsDeltaHedger hedges on the *underlying* limit order book.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/fdmath.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/black_scholes.dart';
import 'package:margin_call/engine/market/pricing.dart';

String seriesId(
  String underlyingId,
  String type,
  double strike,
  int expiryTick,
) {
  return 'OPT:$underlyingId:${type[0]}${jsStr(strike)}:${jsStr(expiryTick)}';
}

List<OptionSeries> listOptionSeries(
  WorldState w,
  String underlyingId,
  List<double> strikes,
  List<int> expiries, [
  List<String> types = const ['CALL', 'PUT'],
  double multiplier = 100,
]) {
  final out = <OptionSeries>[];
  for (final expiryTick in expiries) {
    for (final strike in strikes) {
      for (final type in types) {
        final id = seriesId(underlyingId, type, strike, expiryTick);
        if (w.options[id] != null) continue;
        final s = OptionSeries(
          id: id,
          underlyingId: underlyingId,
          type: type,
          strike: strike,
          expiryTick: expiryTick,
          multiplier: multiplier,
          openInterest: 0,
          expired: false,
        );
        w.options[id] = s;
        out.add(s);
      }
    }
  }
  return out;
}

/// Dealer implied vol: max(base, realized) + bump proportional to net
/// customer-long open interest.
double impliedVolFor(WorldState w, String underlyingId) {
  final v = w.vols[underlyingId];
  if (v == null) return 0.3;
  var netLong = 0.0;
  for (final s in w.options.values) {
    if (s.underlyingId == underlyingId && !s.expired) netLong += s.openInterest;
  }
  return clamp(
    math.max(v.baseVol, v.realizedVol) +
        v.volPerContract * math.max(0, netLong),
    0.05,
    v.maxVol,
  );
}

BsInput optionInputs(WorldState w, OptionSeries s, [double? volOverride]) {
  final und = w.instruments[s.underlyingId];
  return BsInput(
    type: s.type,
    S: markPrice(w, s.underlyingId),
    K: s.strike,
    T: math.max(0, s.expiryTick - w.tick) / ticksPerYear,
    r: riskFreeRate(w, und?.economyId ?? ''),
    sigma: volOverride ?? impliedVolFor(w, s.underlyingId),
  );
}

Greeks optionGreeks(WorldState w, OptionSeries s) {
  return blackScholes(optionInputs(w, s));
}

class OptionQuote {
  OptionQuote({
    required this.seriesId,
    required this.bid,
    required this.ask,
    required this.mid,
    required this.iv,
    required this.greeks,
  });

  String seriesId;
  double bid;
  double ask;
  double mid;
  double iv;
  Greeks greeks;
}

OptionQuote quoteOption(WorldState w, OptionSeries s) {
  final iv = impliedVolFor(w, s.underlyingId);
  final half = w.vols[s.underlyingId]?.halfSpreadVol ?? 0.02;
  final mid = blackScholes(optionInputs(w, s, iv));
  final bid = math.max<double>(
    0,
    blackScholes(optionInputs(w, s, math.max(0.01, iv - half))).price,
  );
  final ask = math.max(
    bid + 0.01,
    blackScholes(optionInputs(w, s, iv + half)).price,
  );
  return OptionQuote(
    seriesId: s.id,
    bid: bid,
    ask: ask,
    mid: mid.price,
    iv: iv,
    greeks: mid,
  );
}

String? dealerAccountId(WorldState w, String underlyingId) {
  for (final a in w.agents) {
    if (a is OptionsDeltaHedgerState &&
        a.underlyingIds.contains(underlyingId)) {
      return a.accountId;
    }
  }
  return null;
}

class OptionTradeResult {
  OptionTradeResult({
    required this.ok,
    required this.contracts,
    required this.premiumPerContract,
    this.reason,
  });

  bool ok;
  double contracts;
  double premiumPerContract;
  String? reason;
}

/// Customer trades `contracts` of a series against the dealer at the dealer's
/// bid/ask.
OptionTradeResult tradeOption(
  WorldState w,
  String accountId,
  String sid,
  String side,
  double contracts,
) {
  final s = w.options[sid];
  if (s == null) throw EngineError('NO_SERIES', 'Unknown option series $sid');
  if (s.expired || s.expiryTick <= w.tick) {
    return OptionTradeResult(
      ok: false,
      contracts: 0,
      premiumPerContract: 0,
      reason: 'Series expired',
    );
  }
  final dealerId = dealerAccountId(w, s.underlyingId);
  if (dealerId == null || dealerId.isEmpty) {
    return OptionTradeResult(
      ok: false,
      contracts: 0,
      premiumPerContract: 0,
      reason: 'No options dealer for underlying',
    );
  }
  if (dealerId == accountId) {
    return OptionTradeResult(
      ok: false,
      contracts: 0,
      premiumPerContract: 0,
      reason: 'Dealer cannot trade with itself',
    );
  }
  final acct = getAccount(w, accountId);
  final dealer = getAccount(w, dealerId);
  final q = quoteOption(w, s);
  final px = side == 'BUY' ? q.ask : q.bid;
  final perContract = px * s.multiplier;
  var n = contracts.floorToDouble();
  final held = acct.options[sid]?.qty ?? 0;
  if (side == 'BUY') {
    if (!acct.unlimited && perContract > 0) {
      n = math.min(n, (math.max(0, acct.cash) / perContract).floorToDouble());
    }
  } else {
    final closing = math.max<double>(0, math.min(n, held));
    // Writing naked options requires a margin account.
    if (n > closing && !acct.margin.enabled) n = closing;
  }
  if (n <= 0) {
    return OptionTradeResult(
      ok: false,
      contracts: 0,
      premiumPerContract: perContract,
      reason: 'Insufficient funds',
    );
  }
  final dq = side == 'BUY' ? n : -n;
  acct.cash -= dq * perContract;
  dealer.cash += dq * perContract;
  _bumpOption(acct, sid, dq, px);
  _bumpOption(dealer, sid, -dq, px);
  s.openInterest = math.max(0, s.openInterest + dq);
  nextSeq(w);
  return OptionTradeResult(
    ok: true,
    contracts: n,
    premiumPerContract: perContract,
  );
}

void _bumpOption(Account acct, String sid, double dq, double px) {
  final op = acct.options.putIfAbsent(
    sid,
    () => OptionPosition(seriesId: sid, qty: 0, avgPremium: px),
  );
  if (op.qty == 0 || op.qty.sign == dq.sign) {
    op.avgPremium =
        (op.avgPremium * op.qty.abs() + px * dq.abs()) / (op.qty + dq).abs();
  }
  op.qty += dq;
  if (op.qty == 0) acct.options.remove(sid);
}

/// Net share-equivalent delta of an account's option book on one underlying.
double netOptionDelta(WorldState w, String accountId, String underlyingId) {
  final acct = w.accounts[accountId];
  if (acct == null) return 0;
  var d = 0.0;
  for (final op in acct.options.values) {
    final s = w.options[op.seriesId];
    if (s == null || s.expired || s.underlyingId != underlyingId) continue;
    d += op.qty * s.multiplier * optionGreeks(w, s).delta;
  }
  return d;
}

double netOptionGamma(WorldState w, String accountId, String underlyingId) {
  final acct = w.accounts[accountId];
  if (acct == null) return 0;
  var g = 0.0;
  for (final op in acct.options.values) {
    final s = w.options[op.seriesId];
    if (s == null || s.expired || s.underlyingId != underlyingId) continue;
    g += op.qty * s.multiplier * optionGreeks(w, s).gamma;
  }
  return g;
}

/// Cash-settle expiring series at intrinsic value of the underlying mark.
void expireOptions(WorldState w) {
  for (final s in w.options.values) {
    if (s.expired || s.expiryTick > w.tick) continue;
    final S = markPrice(w, s.underlyingId);
    final payoff = intrinsic(s.type, S, s.strike) * s.multiplier;
    var paid = 0.0;
    for (final acct in w.accounts.values) {
      final op = acct.options[s.id];
      if (op == null) continue;
      acct.cash += op.qty * payoff;
      if (op.qty > 0) paid += op.qty * payoff;
      acct.options.remove(s.id);
    }
    s
      ..expired = true
      ..openInterest = 0;
    if (paid > 0) {
      emit(
        w,
        'OPTION_EXPIRY',
        '${s.type} ${jsStr(s.strike)} on ${s.underlyingId} expired in the '
            'money (paid ${jsFixed(paid, 0)})',
        {'seriesId': s.id, 'paid': paid},
      );
    }
  }
}

/// Update realized vol estimates from hourly candle closes (EWMA, annualized).
void updateRealizedVols(WorldState w) {
  for (final v in w.vols.values) {
    final c = w.candles[v.underlyingId];
    if (c == null || c.length < 2) continue;
    final a = c[c.length - 1].close;
    final b = c[c.length - 2].close;
    if (a <= 0 || b <= 0) continue;
    final r = fdLog(a / b);
    final inst = r * r * ticksPerYear;
    v.realizedVol = math.sqrt(
      0.97 * v.realizedVol * v.realizedVol + 0.03 * inst,
    );
  }
}
