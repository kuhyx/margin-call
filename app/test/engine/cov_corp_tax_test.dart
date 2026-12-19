import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/tax.dart';

Entity ent(String kind, String j) =>
    Entity(id: 'E', kind: kind, name: 'E', accountId: 'A', jurisdiction: j);

void main() {
  group('withholdingRate', () {
    test('only onshore payers withhold', () {
      expect(withholdingRate('HOLDING_HAVEN', ent('PLAYER', 'X'), 1), 0);
    });
    test('company recipients by jurisdiction', () {
      expect(
        withholdingRate(
          'ONSHORE_HIGH_TAX',
          ent('COMPANY', 'ONSHORE_HIGH_TAX'),
          1,
        ),
        0,
      );
      expect(
        withholdingRate(
          'ONSHORE_HIGH_TAX',
          ent('COMPANY', 'OFFSHORE_HAVEN'),
          1,
        ),
        0.25,
      );
      final hold = ent('COMPANY', 'HOLDING_HAVEN');
      expect(withholdingRate('ONSHORE_HIGH_TAX', hold, 0.1), 0);
      expect(withholdingRate('ONSHORE_HIGH_TAX', hold, 0.05), 0.15);
    });
    test('players and unknown recipients', () {
      expect(
        withholdingRate('ONSHORE_HIGH_TAX', ent('PLAYER', 'OFFSHORE_HAVEN'), 1),
        0.25,
      );
      expect(
        withholdingRate(
          'ONSHORE_HIGH_TAX',
          ent('PLAYER', 'ONSHORE_HIGH_TAX'),
          1,
        ),
        0.15,
      );
      // A company in an unlisted jurisdiction falls through to the default.
      expect(
        withholdingRate('ONSHORE_HIGH_TAX', ent('COMPANY', 'MARS'), 1),
        0.15,
      );
    });
  });

  test('dividendExempt', () {
    expect(dividendExempt('OFFSHORE_HAVEN', 0), isTrue);
    expect(dividendExempt('HOLDING_HAVEN', 0.1), isTrue);
    expect(dividendExempt('HOLDING_HAVEN', 0.09), isFalse);
    expect(dividendExempt('ONSHORE_HIGH_TAX', 1), isFalse);
  });

  group('computeCorporateTax', () {
    test('losses grow the carryforward', () {
      final t = computeCorporateTax('ONSHORE_HIGH_TAX', -100, 50);
      expect(t.tax, 0);
      expect(t.lossUsed, 0);
      expect(t.newCarryforward, 150);
      expect(t.rate, 0.25);
    });
    test('profit uses carryforward then taxes the rest', () {
      final t = computeCorporateTax('ONSHORE_HIGH_TAX', 1000, 400);
      expect(t.lossUsed, 400);
      expect(t.newCarryforward, 0);
      expect(t.tax, 150);
      final t2 = computeCorporateTax('ONSHORE_HIGH_TAX', 100, 400);
      expect(t2.tax, 0);
      expect(t2.newCarryforward, 300);
    });
    test('haven jurisdictions use the residual rate', () {
      expect(computeCorporateTax('HOLDING_HAVEN', 1000, 0).tax, 100);
      expect(computeCorporateTax('OFFSHORE_HAVEN', 1000, 0).tax, 0);
    });
  });

  test('transferTaxRate punishes onshore to offshore only', () {
    expect(transferTaxRate('ONSHORE_HIGH_TAX', 'OFFSHORE_HAVEN'), 0.25);
    expect(transferTaxRate('ONSHORE_HIGH_TAX', 'HOLDING_HAVEN'), 0);
    expect(transferTaxRate('HOLDING_HAVEN', 'OFFSHORE_HAVEN'), 0);
  });
}
