// Free play's currencies: a floating major and Ostland's soft peg, which the
// macro fund (or the player) can break by draining its reserves.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/free_play.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/tabs/macro_tab.dart';
import 'package:margin_call/ui/widgets/order_ticket.dart';

import 'helpers.dart';

void main() {
  test('Ostland peg drains, snaps and floats down', () {
    final w = buildFreePlay(freeCountries.first);
    final fx = w.economies['OST']!.fx!;
    expect(fx.regime, 'PEGGED');
    run(w, freePlayTicks);
    expect(w.counters.pegSnaps, 1);
    expect(fx.regime, 'FREE_FLOATING');
    expect(markPrice(w, 'FX:OSK'), lessThan(fx.floorPrice * 0.95));
  });

  testWidgets('Macro tab shows the peg band, reserves and defense', (t) async {
    final w = buildFreePlay(freeCountries.first);
    final ost = w.economies['OST']!;
    ost.fx!.reserves = ost.fx!.initialReserves * 0.3;
    ost.policyMode = 'PEG_DEFENSE';
    await pumpBody(t, MacroTab(s: makeSnapshot(w, null)));
    expect(find.text('Peg band'), findsOneWidget);
    expect(find.text('Reserves'), findsOneWidget);
    expect(find.text('Defense'), findsOneWidget);
    expect(find.text('floating'), findsOneWidget);
    ost.fx!
      ..regime = 'FREE_FLOATING'
      ..snapped = true;
    await pumpBody(t, MacroTab(s: makeSnapshot(w, null)));
    expect(find.text('peg broken, floating'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the ticket tells what a currency short costs', (t) async {
    final w = buildFreePlay(freeCountries.first);
    final s = makeSnapshot(w, 'FX:OSK');
    final row = s.instruments.firstWhere((i) => i.id == 'FX:OSK');
    expect(row.carry, contains('Shorting OSK borrows it at'));
    expect(s.instruments.first.carry, isNull);
    await pumpBody(t, OrderTicket(inst: row, run: (_, _) {}));
    expect(find.textContaining('Shorting OSK'), findsOneWidget);
  });
}
