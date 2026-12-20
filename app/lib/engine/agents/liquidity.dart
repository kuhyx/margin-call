/// Liquidity providers: MarketMaker (layered quotes + ETF arb) and
/// OptionsDeltaHedger.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/etf.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';

// ───── MarketMaker: layered quotes with inventory skew (ABIDES-style) ─────

void stepMarketMaker(WorldState w, MarketMakerState a) {
  final acct = getAccount(w, a.accountId);
  for (final q in a.quotes) {
    final inst = w.instruments[q.instrumentId];
    final book = w.books[q.instrumentId];
    if (inst == null || book == null || inst.delisted || inst.halted) continue;
    cancelAllForAccount(book, acct.id, 'MM');
    var ttl = double.infinity;
    if (inst is FutureInstrument) ttl = (inst.expiryTick - w.tick).toDouble();
    final inv = acct.positions[inst.id]?.qty ?? 0.0;
    // A margin-called MM still quotes the side that shrinks its position
    // (a short MM keeps bidding), so the book never goes dark.
    final called = acct.status == 'LIQUIDATING';
    if (called && inv == 0) continue;
    // Never quote through another participant's best price (post-only):
    // quotes rest at the touch instead of trading into e.g. a peg floor.
    final otherBid = bestBid(book);
    final otherAsk = bestAsk(book);
    final last = book.lastPrice ?? inst.referencePrice;
    final anchor = q.anchor == 'NAV' && inst is EtfInstrument
        ? etfNav(w, inst)
        : q.anchor == 'FAIR'
        ? fairValue(w, inst)
        : last;
    var ref = q.anchor == 'LAST' ? last : last + (anchor - last) * q.fairWeight;
    final scale = math.max(
      math.max(ref.abs(), q.minHalfSpread * 20),
      inst.tickSize * 10,
    );
    // Skew by the excess over the neutral inventory, not by the stock the
    // dealer was seeded with (that leaned every print ~1.5% lower: a ratchet).
    final target = q.targetInventory ??= inv;
    ref -=
        clamp((inv - target) / math.max(1.0, q.maxInventory), -1, 1) *
        q.inventorySkew *
        scale;
    final half = math.max(
      math.max(q.minHalfSpread, (scale * q.halfSpreadBps) / 10000),
      inst.tickSize,
    );
    final step = math.max(inst.tickSize, (scale * q.levelStepBps) / 10000);
    final withdrawing = ttl <= q.withdrawBeforeExpiry;
    for (var i = 0; i < q.levels; i++) {
      final size = q.sizePerLevel * (1 + i * 0.5);
      var bidPx = ref - half - i * step;
      var askPx = ref + half + i * step;
      if (otherAsk != null) {
        bidPx = math.min(bidPx, otherAsk - inst.tickSize * (1 + i));
      }
      if (otherBid != null) {
        askPx = math.max(askPx, otherBid + inst.tickSize * (1 + i));
      }
      // Near expiry an MM without storage will not *add* long futures
      // exposure.
      if (inv < q.maxInventory &&
          !(withdrawing && inv >= 0) &&
          !(called && inv > 0)) {
        submitOrder(
          w,
          LimitOrderRequest(
            accountId: acct.id,
            instrumentId: inst.id,
            side: 'BUY',
            qty: size,
            price: bidPx,
            tag: 'MM',
          ),
        );
      }
      if (inv > -q.maxInventory &&
          !(withdrawing && inv <= 0) &&
          !(called && inv < 0)) {
        submitOrder(
          w,
          LimitOrderRequest(
            accountId: acct.id,
            instrumentId: inst.id,
            side: 'SELL',
            qty: size,
            price: askPx,
            tag: 'MM',
          ),
        );
      }
    }
  }
  for (final arb in a.etfArb) {
    final etf = w.instruments[arb.etfId];
    if (etf == null || etf is! EtfInstrument) continue;
    final nav = etfNav(w, etf);
    final book = w.books[etf.id];
    if (book == null || nav <= 0) continue;
    final bid = bestBid(book);
    final ask = bestAsk(book);
    final thr = nav * (arb.thresholdBps / 10000);
    if (bid != null && bid > nav + thr) {
      // Premium: buy basket, create units, sell ETF.
      final made = createEtfUnits(
        w,
        acct.id,
        etf.id,
        arb.maxUnitsPerTick.toDouble(),
        true,
      );
      if (made > 0) {
        submitOrder(
          w,
          MarketOrderRequest(
            accountId: acct.id,
            instrumentId: etf.id,
            side: 'SELL',
            qty: made,
            tag: 'AGENT',
          ),
        );
      }
    } else if (ask != null && ask < nav - thr) {
      // Discount: buy ETF, redeem, sell basket.
      final r = submitOrder(
        w,
        MarketOrderRequest(
          accountId: acct.id,
          instrumentId: etf.id,
          side: 'BUY',
          qty: arb.maxUnitsPerTick.toDouble(),
          tag: 'AGENT',
        ),
      );
      if (r.filledQty > 0) {
        redeemEtfUnits(w, acct.id, etf.id, r.filledQty, true);
      }
    }
  }
}

// ───── OptionsDeltaHedger: Held_Shares = −Net_Option_Delta ─────

void stepDeltaHedger(WorldState w, OptionsDeltaHedgerState a) {
  final acct = getAccount(w, a.accountId);
  for (final uid in a.underlyingIds) {
    final inst = w.instruments[uid];
    if (inst == null || inst.delisted || inst.halted) continue;
    final netDelta = netOptionDelta(w, acct.id, uid);
    a.lastNetDelta[uid] = netDelta;
    final target = -netDelta;
    final held = acct.positions[uid]?.qty ?? 0.0;
    final diff = target - held;
    if (diff.abs() < a.rebalanceThreshold) continue;
    final qty = math.min(diff.abs(), a.maxOrderPerTick.toDouble());
    final side = diff > 0 ? 'BUY' : 'SELL';
    final res = submitOrder(
      w,
      MarketOrderRequest(
        accountId: acct.id,
        instrumentId: uid,
        side: side,
        qty: qty,
        tag: 'HEDGE',
      ),
    );
    if (side == 'BUY') {
      a.hedgeVolumeBought += res.filledQty;
      w.counters.hedgeSharesBought += res.filledQty;
    } else {
      a.hedgeVolumeSold += res.filledQty;
    }
  }
}
