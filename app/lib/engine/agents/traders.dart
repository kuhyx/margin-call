/// Directional traders: FundamentalValueFund, MomentumChaser and NoiseTrader.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/rng.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/pricing.dart';

// ───── FundamentalValueFund ─────

void stepValueFund(WorldState w, FundamentalValueFundState a) {
  final acct = getAccount(w, a.accountId);
  if (acct.status == 'LIQUIDATING') return;
  for (final t in a.targets) {
    final inst = w.instruments[t.instrumentId];
    final book = w.books[t.instrumentId];
    if (inst == null || book == null || inst.delisted || inst.halted) continue;
    if (w.tick % ticksPerQuarter == 0 || a.beliefs[t.instrumentId] == null) {
      a.beliefs[t.instrumentId] = 1 + t.beliefNoise * randNormal(w.rng);
    }
    final model = t.model == 'FIXED' ? t.fixedValue : fairValue(w, inst);
    final fv = model * (a.beliefs[t.instrumentId] ?? 1);
    final px = markPrice(w, inst.id);
    final held = acct.positions[inst.id]?.qty ?? 0.0;
    double target;
    if (inst is FutureInstrument &&
        inst.expiryTick - w.tick <= t.closeBeforeExpiry) {
      target = 0; // no storage: must be flat before delivery
    } else {
      final mis = (fv - px) / math.max(fv.abs(), 1e-9);
      if (mis.abs() < t.threshold) {
        target = held;
      } else {
        target = mis > 0
            ? t.maxPosition * clamp((mis - t.threshold) / 0.1, 0, 1)
            : t.minPosition * clamp((-mis - t.threshold) / 0.1, 0, 1);
      }
    }
    final diff = target - held;
    if (diff.abs() < 1e-6) continue;
    final qty = math.min(
      math.min(diff.abs() * t.aggressiveness + 1, t.clip),
      diff.abs(),
    );
    final side = diff > 0 ? 'BUY' : 'SELL';
    final expiring =
        inst is FutureInstrument &&
        inst.expiryTick - w.tick <= t.closeBeforeExpiry;
    if (expiring) {
      submitOrder(
        w,
        MarketOrderRequest(
          accountId: acct.id,
          instrumentId: inst.id,
          side: side,
          qty: qty,
          tag: 'AGENT',
        ),
      );
    } else {
      final edge = math.max(inst.tickSize, px.abs() * 0.002);
      submitOrder(
        w,
        LimitOrderRequest(
          accountId: acct.id,
          instrumentId: inst.id,
          side: side,
          qty: qty,
          price: side == 'BUY' ? px + edge : px - edge,
          tag: 'AGENT',
        ),
      );
    }
  }
  for (final s in a.cdsStrategy) {
    if (s.bought) continue;
    final c = w.companies[s.referenceCompanyId];
    if (c == null || c.status != 'ACTIVE') continue;
    try {
      final k = buyCds(
        w,
        buyerAccountId: acct.id,
        referenceCompanyId: c.id,
        notional: s.notional,
        years: 5,
      );
      if (k.spreadBps > s.maxSpreadBps) {
        w.cds.remove(k.id);
      } else {
        s.bought = true;
      }
    } on EngineError {
      /* no dealer available */
    }
  }
}

// ───── MomentumChaser (retail crowd; can buy OTM calls) ─────

void stepMomentum(WorldState w, MomentumChaserState a) {
  final acct = getAccount(w, a.accountId);
  if (w.tick % ticksPerDay == 0) a.hype *= 1 - a.hypeDecayPerDay;
  if (acct.status == 'LIQUIDATING') return;
  for (final iid in a.instrumentIds) {
    final inst = w.instruments[iid];
    if (inst == null || inst.delisted || inst.halted) continue;
    final candles = w.candles[iid] ?? const <Candle>[];
    final px = markPrice(w, iid);
    final past = candles.length > a.lookbackTicks
        ? candles[candles.length - 1 - a.lookbackTicks].close
        : (candles.isNotEmpty ? candles[0].close : px);
    final ret = past != 0 ? (px - past) / past.abs() : 0.0;
    final held = acct.positions[iid]?.qty ?? 0.0;
    final peak = math.max(a.peakPrice[iid] ?? px, px);
    a.peakPrice[iid] = held > 0 ? peak : px;
    final signal = ret + a.hype * 0.05;
    if (held > 0 && px < peak * (1 - a.trailingStop) && a.hype < 0.3) {
      submitOrder(
        w,
        MarketOrderRequest(
          accountId: acct.id,
          instrumentId: iid,
          side: 'SELL',
          qty: math.min(held, a.clip * 2),
          tag: 'AGENT',
        ),
      );
      continue;
    }
    final noise = rand(w.rng);
    if (signal > a.entryThreshold &&
        held < a.maxPosition &&
        noise < 0.6 + a.hype * 0.4) {
      submitOrder(
        w,
        MarketOrderRequest(
          accountId: acct.id,
          instrumentId: iid,
          side: 'BUY',
          qty: a.clip * (1 + a.hype),
          tag: 'AGENT',
        ),
      );
    } else if (signal < -a.entryThreshold && noise < 0.5) {
      if (held > 0) {
        submitOrder(
          w,
          MarketOrderRequest(
            accountId: acct.id,
            instrumentId: iid,
            side: 'SELL',
            qty: math.min(held, a.clip),
            tag: 'AGENT',
          ),
        );
      } else if (a.allowShort && held > -a.maxPosition) {
        submitOrder(
          w,
          MarketOrderRequest(
            accountId: acct.id,
            instrumentId: iid,
            side: 'SELL',
            qty: a.clip,
            tag: 'AGENT',
          ),
        );
      }
    }
    final cb = a.callBuying;
    if (cb != null && a.hype > 0.2 && px > 0) {
      var optHeld = 0.0;
      for (final op in acct.options.values) {
        if (w.options[op.seriesId]?.underlyingId == iid) optHeld += op.qty;
      }
      if (optHeld < cb.maxContracts) {
        final strikeStep = px >= 50
            ? 10.0
            : px >= 10
            ? 5.0
            : 1.0;
        final strike = math.max(
          strikeStep,
          ((px * cb.moneyness) / strikeStep).ceilToDouble() * strikeStep,
        );
        final expiry =
            ((w.tick + cb.expiryOffsetTicks) ~/ ticksPerDay + 1) * ticksPerDay;
        final sid = seriesId(iid, 'CALL', strike, expiry);
        if (w.options[sid] == null) {
          listOptionSeries(w, iid, [strike], [expiry], ['CALL']);
        }
        final n = math.max<double>(1, jsRound(cb.contractsPerTick * a.hype));
        tradeOption(
          w,
          acct.id,
          sid,
          'BUY',
          math.min(n, cb.maxContracts - optHeld),
        );
      }
    }
  }
}

// ───── NoiseTrader (everyday flow that ignores price) ─────

void stepNoise(WorldState w, NoiseTraderState a) {
  final acct = getAccount(w, a.accountId);
  if (acct.status == 'LIQUIDATING') return;
  for (final iid in a.instrumentIds) {
    final inst = w.instruments[iid];
    if (inst == null || inst.delisted || inst.halted) continue;
    final held = acct.positions[iid]?.qty ?? 0.0;
    final base = a.baseline[iid] ??= held;
    if (rand(w.rng) >= a.orderProbability) continue;
    // Even odds at the starting holding, never further than maxDeviation.
    final lean = clamp((held - base) / math.max(1.0, a.maxDeviation), -1, 1);
    final side = rand(w.rng) < 0.5 * (1 - lean) ? 'BUY' : 'SELL';
    final qty = a.clip * (0.5 + rand(w.rng));
    submitOrder(
      w,
      MarketOrderRequest(
        accountId: acct.id,
        instrumentId: iid,
        side: side,
        qty: qty,
        tag: 'AGENT',
      ),
    );
  }
}
