// Round-trips every generated type variant with all optional fields set.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';

Map<String, dynamic> viaJson(Map<String, Object?> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

/// fromJson(toJson(x)).toJson() must equal x.toJson(); returns the copy.
T roundTrip<T>(
  T x,
  Map<String, Object?> Function(T) to,
  T Function(Map<String, dynamic>) from,
) {
  final j = viaJson(to(x));
  final y = from(j);
  expect(jsonEncode(to(y)), jsonEncode(j));
  return y;
}

Covenants cov() => Covenants(maxDebtToEbitda: 4.5, minInterestCoverage: 2.5);

Map<String, Object?> baseJson(String kind) => {
  'kind': kind,
  'id': 'I:$kind',
  'symbol': kind,
  'name': 'n $kind',
  'economyId': 'US',
  'tickSize': 0.01,
  'multiplier': 1.0,
  'listed': true,
  'shortable': true,
  'borrowSpread': 0.01,
  'maxShortInterest': 0.5,
  'shortInterest': 3.0,
  'referencePrice': 12.5,
  'halted': false,
  'delisted': false,
};

void main() {
  group('instruments', () {
    test('bond with all optionals', () {
      final b = BondInstrument.fromJson(
        viaJson({
          ...baseJson('BOND'),
          'issuerCompanyId': 'C1',
          'issuerAccountId': 'ACC:C1',
          'face': 100.0,
          'couponRate': 0.05,
          'issueTick': 1,
          'maturityTick': 9000,
          'unitsOutstanding': 10.0,
          'seniority': 'SENIOR',
          'covenants': cov().toJson(),
          'rating': 'BBB',
          'defaulted': false,
          'recoveryRate': 0.4,
        }),
      );
      expect(b.kind, 'BOND');
      expect(b.issuerCompanyId, 'C1');
      expect(b.recoveryRate, 0.4);
      expect(b.covenants.maxDebtToEbitda, 4.5);
      final c = roundTrip<Instrument>(
        b,
        (x) => x.toJson(),
        Instrument.fromJson,
      );
      expect(c, isA<BondInstrument>());
      expect((c as BondInstrument).covenants.minInterestCoverage, 2.5);
    });

    test('bond with optionals null and covenants empty', () {
      final j = viaJson({
        ...baseJson('BOND'),
        'issuerCompanyId': null,
        'issuerAccountId': 'A',
        'face': 100.0,
        'couponRate': 0.05,
        'issueTick': 1,
        'maturityTick': 9000,
        'unitsOutstanding': 10.0,
        'seniority': 'SENIOR',
        'covenants': Covenants().toJson(),
        'rating': 'AAA',
        'defaulted': true,
        'recoveryRate': null,
      });
      final b = BondInstrument.fromJson(j);
      expect(b.issuerCompanyId, isNull);
      expect(b.recoveryRate, isNull);
      expect(b.covenants.maxDebtToEbitda, isNull);
      roundTrip<Instrument>(b, (x) => x.toJson(), Instrument.fromJson);
    });

    test('future with final settlement', () {
      final f = Instrument.fromJson(
        viaJson({
          ...baseJson('FUTURE'),
          'commodityId': 'OIL',
          'expiryTick': 500,
          'contractSize': 1000.0,
          'settled': true,
          'finalSettlementPrice': 71.25,
        }),
      );
      expect(f, isA<FutureInstrument>());
      expect((f as FutureInstrument).finalSettlementPrice, 71.25);
      roundTrip<Instrument>(f, (x) => x.toJson(), Instrument.fromJson);
    });

    test('preferred with convertible terms', () {
      final p = Instrument.fromJson(
        viaJson({
          ...baseJson('PREFERRED'),
          'companyId': 'C1',
          'sharesOutstanding': 100.0,
          'par': 25.0,
          'fixedDividend': 1.5,
          'voting': true,
          'convertible': ConvertibleTerms(commonPerPreferred: 2.5).toJson(),
          'cumulativeArrears': 3.0,
        }),
      );
      p as PreferredInstrument;
      expect(p.convertible!.commonPerPreferred, 2.5);
      expect(p.cumulativeArrears, 3.0);
      roundTrip<Instrument>(p, (x) => x.toJson(), Instrument.fromJson);
      p.convertible = null;
      final q = roundTrip<Instrument>(
        p,
        (x) => x.toJson(),
        Instrument.fromJson,
      );
      expect((q as PreferredInstrument).convertible, isNull);
    });

    test('etf with basket', () {
      final e = Instrument.fromJson(
        viaJson({
          ...baseJson('ETF'),
          'basket': [
            BasketLeg(instrumentId: 'EQ:A', qtyPerUnit: 2.0).toJson(),
            BasketLeg(instrumentId: 'EQ:B', qtyPerUnit: 0.5).toJson(),
          ],
          'unitsOutstanding': 40.0,
          'sponsorAccountId': 'ACC:S',
          'creationUnit': 10.0,
          'creationFeeBps': 5.0,
        }),
      );
      e as EtfInstrument;
      expect(e.kind, 'ETF');
      expect(e.basket.map((l) => l.instrumentId), ['EQ:A', 'EQ:B']);
      expect(e.basket[1].qtyPerUnit, 0.5);
      roundTrip<Instrument>(e, (x) => x.toJson(), Instrument.fromJson);
    });

    test('unknown kind throws', () {
      expect(() => Instrument.fromJson({'kind': 'NOPE'}), throwsArgumentError);
    });
  });

  group('entities', () {
    test('loan and swap', () {
      final loan = roundTrip(
        Loan(
          id: 'L1',
          kind: 'TERM',
          lenderAccountId: 'A',
          borrowerAccountId: 'B',
          principal: 1000,
          rateType: 'FIXED',
          fixedRate: 0.04,
          spread: 0.01,
          economyId: 'US',
          originationTick: 3,
          maturityTick: 99,
          seniority: 'SENIOR',
          covenants: cov(),
          status: 'ACTIVE',
          interestPaid: 12,
        ),
        (x) => x.toJson(),
        Loan.fromJson,
      );
      expect(loan.covenants.maxDebtToEbitda, 4.5);
      expect(loan.maturityTick, 99);
      for (final fx in <String?>['FX:EURUSD', null]) {
        final s = roundTrip(
          SwapContract(
            id: 'S1',
            kind: 'FX',
            partyAAccountId: 'A',
            partyBAccountId: 'B',
            notional: 1e6,
            fixedRate: 0.03,
            economyId: 'US',
            fxInstrumentId: fx,
            strikeRate: 1.1,
            startTick: 1,
            maturityTick: 50,
            status: 'ACTIVE',
            netPaidToA: -5,
          ),
          (x) => x.toJson(),
          SwapContract.fromJson,
        );
        expect(s.fxInstrumentId, fx);
      }
    });

    test('mortgage pool with holder', () {
      final j = {
        'id': 'P1',
        'name': 'pool',
        'economyId': 'US',
        'originalPrincipal': 100.0,
        'principal': 90.0,
        'variableShare': 0.5,
        'fixedRate': 0.05,
        'spread': 0.02,
        'originationLtv': 0.8,
        'originationPriceIndex': 100.0,
        'affordabilityRate': 0.3,
        'subprime': true,
        'recoveryRate': 0.6,
        'amortizationRate': 0.01,
        'defaultRate': 0.02,
        'cumulativeDefaults': 1.0,
        'cumulativeLosses': 0.5,
        'lastInterest': 0.1,
        'trancheIds': ['M1', 'M2'],
        'holderAccountId': 'ACC:H',
      };
      final p = roundTrip(
        MortgagePool.fromJson(j),
        (x) => x.toJson(),
        MortgagePool.fromJson,
      );
      expect(p.holderAccountId, 'ACC:H');
      expect(p.trancheIds, ['M1', 'M2']);
    });

    test('greeks', () {
      final g = roundTrip(
        Greeks(
          price: 1,
          delta: 0.5,
          gamma: 0.1,
          theta: -0.2,
          vega: 0.3,
          rho: 0.4,
        ),
        (x) => x.toJson(),
        Greeks.fromJson,
      );
      expect(g.theta, -0.2);
    });

    test('stop order with and without limit', () {
      for (final lp in <double?>[9.5, null]) {
        final s = roundTrip(
          StopOrder(
            id: 'S',
            accountId: 'A',
            instrumentId: 'I',
            side: 'SELL',
            stopPrice: 9,
            qty: 4,
            limitPrice: lp,
            seq: 7,
            tick: 2,
            tag: 'T',
          ),
          (x) => x.toJson(),
          StopOrder.fromJson,
        );
        expect(s.limitPrice, lp);
      }
    });
  });
}
