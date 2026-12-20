// Realistic FX depth: in 1992 sterling was a ~$1tn-a-day market. A $5M
// ticket must not move it; only a reserve-draining attack breaks the peg.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/sim/engine.dart';

void main() {
  for (final side in ['BUY', 'SELL']) {
    test('1992: a 2M GBP market $side barely dents the pound', () {
      final w = getScenario('black-wednesday-1992')!.build();
      run(w, 100);
      final book = w.books['FX:GBP']!;
      final mid = (bestBid(book)! + bestAsk(book)!) / 2;
      final r = submitOrder(
        w,
        MarketOrderRequest(
          accountId: 'ACC:PLAYER',
          instrumentId: 'FX:GBP',
          side: side,
          qty: 2000000,
        ),
      );
      expect(r.filledQty, closeTo(2000000, 1e-6));
      expect((r.avgPrice! - mid).abs() / mid, lessThan(0.001));
      expect((book.lastPrice! - mid).abs() / mid, lessThan(0.001));
    });
  }
}
