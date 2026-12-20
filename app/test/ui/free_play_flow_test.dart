// Free play is a live market with no news: every stock and the floating
// major trade every day, and prices follow what the companies are worth
// (dealers re-quote toward fair value; everyday flow trades both ways).
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/market/pricing.dart';
import 'package:margin_call/engine/sim/engine.dart';
import 'package:margin_call/ui/free_play.dart';

void main() {
  for (final c in freeCountries) {
    test('${c.name}: every listed market trades daily, priced near worth', () {
      final w = buildFreePlay(c);
      final days = <String, Set<int>>{};
      for (var t = 0; t < freePlayTicks; t++) {
        run(w, 1);
        for (final f in w.recentFills) {
          if (f.tick == w.tick) {
            (days[f.instrumentId] ??= {}).add(w.tick ~/ 8);
          }
        }
      }
      for (final iid in w.books.keys) {
        if (iid == 'FX:OSK') continue; // the peg: see free_play_fx_test
        expect(days[iid]!.length, greaterThanOrEqualTo(55), reason: iid);
        final fv = fairValue(w, w.instruments[iid]!);
        final px = w.books[iid]!.lastPrice!;
        expect((px / fv - 1).abs(), lessThan(0.07), reason: '$iid $px/$fv');
      }
    });
  }
}
