// Real scale everywhere: in every scenario and every free-play country, a
// market order for the player's whole starting cash fills close to the mid
// (a deep market barely notices one trader; crises come from the world).
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/sim/engine.dart';
import 'package:margin_call/ui/free_play.dart';

final _worlds = <String, WorldState Function()>{
  for (final s in scenarios) s.id: s.build,
  for (final c in freeCountries) freePlayId(c.id): () => buildFreePlay(c),
};

void main() {
  _worlds.forEach((id, build) {
    for (final side in ['BUY', 'SELL']) {
      test('$id: a $side of all the player cash barely moves any market', () {
        final probe = build();
        run(probe, 20);
        final cash = probe.accounts['ACC:PLAYER']!.cash;
        final quoted = [
          for (final MapEntry(key: iid, value: b) in probe.books.entries)
            if (bestBid(b) != null && bestAsk(b) != null) iid,
        ];
        expect(quoted, isNotEmpty);
        for (final iid in quoted) {
          final w = build();
          run(w, 20);
          final book = w.books[iid]!;
          final mid = (bestBid(book)! + bestAsk(book)!) / 2;
          final qty = (0.9 * cash / (mid * w.instruments[iid]!.multiplier))
              .floor();
          // A sell unloads a holding (some books cannot be shorted).
          if (side == 'SELL') giveUnits(w, 'ACC:PLAYER', iid, qty.toDouble());
          final r = submitOrder(
            w,
            MarketOrderRequest(
              accountId: 'ACC:PLAYER',
              instrumentId: iid,
              side: side,
              qty: qty.toDouble(),
            ),
          );
          expect(
            r.filledQty,
            closeTo(qty, 1e-6),
            reason: '$iid ${r.status} ${r.reason}',
          );
          final impact = (book.lastPrice! - mid).abs() / mid;
          expect(impact, lessThan(0.01), reason: '$iid moved $impact');
        }
      });
    }
  });
  // A dealer seeded with stock used to lean its quotes down every tick, so
  // each small print came in lower: 16 one-share buys dragged ACME 79 -> 63.
  _worlds.forEach((id, build) {
    test('$id: small buys do not ratchet any price down', () {
      final probe = build();
      run(probe, 20);
      for (final MapEntry(key: iid, value: b) in probe.books.entries) {
        if (bestBid(b) == null || bestAsk(b) == null) continue;
        final calm = build();
        final poked = build();
        run(calm, 20);
        run(poked, 20);
        for (var i = 0; i < 16; i++) {
          submitOrder(
            poked,
            MarketOrderRequest(
              accountId: 'ACC:PLAYER',
              instrumentId: iid,
              side: 'BUY',
              qty: 1,
            ),
          );
          run(calm, 1);
          run(poked, 1);
        }
        // Only quiet markets: one the calm world re-priced by itself (2008's
        // mezzanine) or whose last print is stale far from its fair value
        // (2008's equity tranche) is discovering a price, and extra prints
        // just get it there sooner.
        final start = markPrice(probe, iid);
        final fair = fairValue(calm, calm.instruments[iid]!);
        final stale =
            calm.books[iid]!.lastTradeTick <= 20 &&
            (fair / start - 1).abs() > 0.05;
        if (stale || (markPrice(calm, iid) / start - 1).abs() > 0.05) continue;
        final drift = markPrice(poked, iid) / markPrice(calm, iid) - 1;
        expect(drift, greaterThan(-0.02), reason: '$iid drifted $drift');
      }
    });
  });
}
