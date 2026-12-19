// Runtime (non-const) construction of the command types the GUI never builds,
// dispatched against a scenario that lacks their targets.
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';

void main() {
  test('commands without a target are rejected, not thrown', () {
    final w = getScenario('gamma-squeeze-2021')!.build(null);
    var units = 1.0; // non-const so the constructors run at runtime
    final commands = <Command>[
      BuyCdsCommand(referenceCompanyId: 'NONE', notional: units, years: 1),
      EnterSwapCommand(kind: 'IRS', notional: units, years: 1),
      BuyPropertyCommand(economyId: 'NONE', units: units),
      LeaseStorageCommand(commodityId: 'NONE', capacity: units),
      EtfCreateCommand(etfId: 'NONE', units: units),
      EtfRedeemCommand(etfId: 'NONE', units: units),
    ];
    units = 2;
    final types = <String>[];
    for (final c in commands) {
      types.add(c.type);
      final r = dispatch(w, c);
      if (c is! EnterSwapCommand) expect(r.ok, isFalse, reason: c.type);
    }
    expect(types, hasLength(6));
    expect(units, 2);
  });
}
