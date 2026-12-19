// The delta hedger sells shares it holds above -net option delta.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/agents/liquidity.dart';
import 'package:margin_call/engine/engine.dart';

void main() {
  test('long shares, no options: the hedger sells down to zero', () {
    final w = getScenario('gamma-squeeze-2021')!.build();
    run(w, 1);
    final a = w.agents.whereType<OptionsDeltaHedgerState>().first;
    final acct = w.accounts[a.accountId]!;
    final eq = a.underlyingIds.first;
    acct.positions[eq] = Position(qty: 500, avgCost: 20, realizedPnl: 0);
    stepDeltaHedger(w, a);
    expect(a.hedgeVolumeSold, greaterThan(0));
  });
}
