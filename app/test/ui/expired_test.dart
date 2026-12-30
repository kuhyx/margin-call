// An expired future stays in the watch list with its settlement price.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/tabs/markets_tab.dart';

import 'package:margin_call/ui/widgets/order_ticket.dart';
import 'helpers.dart';

void main() {
  testWidgets('front month expires: shown as expired, no ticket', (t) async {
    final w = world('negative-oil-2020');
    run(w, 162);
    final s = snap(w, 'FUT:CLK20');
    final row = s.selectedRow!;
    expect(row.settledAt, isNotNull);
    expect(row.price, row.settledAt);
    expect(s.instruments.first.settledAt, isNull);
    await pumpBody(t, MarketsTab(s: s, run: Runs().call, onSelect: (_) {}));
    expect(find.text('CLK20 expired'), findsOneWidget);
    expect(find.textContaining('Expired: '), findsOneWidget);
    expect(find.byType(OrderTicket), findsNothing);
  });
}
