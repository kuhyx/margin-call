import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/swaps.dart';
import 'package:margin_call/engine/market/pricing.dart';

import 'cov_inst_world.dart';

void main() {
  group('swapDealerAccountId', () {
    test('first ACTIVE bank, else null', () {
      final r = instWorld();
      expect(swapDealerAccountId(r.w), r.bank);
      r.w.companies['BANK']!.status = 'BANKRUPT';
      expect(swapDealerAccountId(r.w), isNull);
    });
  });

  group('fxForwardRate', () {
    test('covered interest parity', () {
      final r = instWorld();
      final s = markPrice(r.w, 'FX:EUR');
      expect(s, 1.1);
      expect(fxForwardRate(r.w, 'FX:EUR', 1), closeTo(s * 1.04 / 1.02, 1e-12));
    });
    test('rejects non-FX instrument', () {
      final r = instWorld();
      expect(() => fxForwardRate(r.w, 'EQ:ACME', 1), throwsCode('NOT_FX'));
    });
  });

  group('enterSwap errors', () {
    final code = throwsCode;

    test('NO_SWAP_DEALER when no bank and no counterparty', () {
      final r = instWorld();
      r.w.companies['BANK']!.status = 'BANKRUPT';
      expect(
        () => enterSwap(
          r.w,
          kind: 'IRS',
          partyAAccountId: r.a,
          notional: 1000,
          years: 1,
        ),
        code('NO_SWAP_DEALER'),
      );
    });
    test('SELF_SWAP', () {
      final r = instWorld();
      expect(
        () => enterSwap(
          r.w,
          kind: 'IRS',
          partyAAccountId: r.a,
          partyBAccountId: r.a,
          notional: 1000,
          years: 1,
        ),
        code('SELF_SWAP'),
      );
    });
    test('NEED_FX for CCS without an FX instrument', () {
      final r = instWorld();
      for (final id in [null, '']) {
        expect(
          () => enterSwap(
            r.w,
            kind: 'CCS',
            partyAAccountId: r.a,
            notional: 1000,
            years: 1,
            fxInstrumentId: id,
          ),
          code('NEED_FX'),
        );
      }
    });
    test('NOT_FX for a non-FX instrument', () {
      final r = instWorld();
      expect(
        () => enterSwap(
          r.w,
          kind: 'FX_FORWARD',
          partyAAccountId: r.a,
          notional: 1000,
          years: 1,
          fxInstrumentId: 'EQ:ACME',
        ),
        code('NOT_FX'),
      );
    });
  });

  group('enterSwap contracts', () {
    test('IRS defaults: par + 10bp fixed, dealer as party B', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000000,
        years: 2,
      );
      expect(s.partyBAccountId, r.bank);
      expect(s.fixedRate, closeTo(0.041, 1e-15));
      expect(s.economyId, 'US');
      expect(s.strikeRate, 0);
      expect(s.maturityTick, 2 * ticksPerYear);
      expect(r.w.swaps[s.id], same(s));
    });
    test('IRS with explicit fixed rate, economy and counterparty', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        partyBAccountId: r.b,
        economyId: 'EU',
        fixedRate: 0.05,
        notional: 1000,
        years: 1,
      );
      expect(s.fixedRate, 0.05);
      expect(s.economyId, 'EU');
      expect(s.partyBAccountId, r.b);
    });
    test('FX forward strike = CIP forward; CCS strike = spot', () {
      final r = instWorld();
      final f = enterSwap(
        r.w,
        kind: 'FX_FORWARD',
        partyAAccountId: r.a,
        notional: 110000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      expect(f.strikeRate, closeTo(1.1 * 1.04 / 1.02, 1e-12));
      expect(f.fixedRate, 0);
      expect(f.economyId, 'EU');
      final c = enterSwap(
        r.w,
        kind: 'CCS',
        partyAAccountId: r.a,
        notional: 110000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      expect(c.strikeRate, 1.1);
    });
  });

  group('cash flows', () {
    const dt = 1 / ticksPerYear;
    test('IRS accrues (floating - fixed) per tick, nets to B', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000000,
        years: 1,
        fixedRate: 0.03,
      );
      final a0 = r.w.accounts[r.a]!.cash;
      final b0 = r.w.accounts[r.bank]!.cash;
      accrueSwaps(r.w);
      final flow = 1000000 * (0.04 - 0.03) * dt;
      expect(r.w.accounts[r.a]!.cash - a0, closeTo(flow, 1e-6));
      expect(b0 - r.w.accounts[r.bank]!.cash, closeTo(flow, 1e-6));
      expect(s.netPaidToA, closeTo(flow, 1e-12));
      expect(s.status, 'ACTIVE');
    });
    test('CCS per-tick flow and final exchange at maturity', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'CCS',
        partyAAccountId: r.a,
        notional: 110000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      accrueSwaps(r.w);
      // units = 100000, spot 1.1, rd 4%, rf 2%
      expect(
        s.netPaidToA,
        closeTo((110000 * 0.04 - 100000 * 1.1 * 0.02) * dt, 1e-9),
      );
      // move the spot and mature
      r.w.instruments['FX:EUR']!.referencePrice = 1.21;
      r.w.tick = s.maturityTick;
      final before = s.netPaidToA;
      accrueSwaps(r.w);
      expect(s.status, 'MATURED');
      final tickFlow = (110000 * 0.04 - 100000 * 1.21 * 0.02) * dt;
      expect(
        s.netPaidToA - before,
        closeTo(tickFlow + 110000 - 100000 * 1.21, 1e-9),
      );
      // matured swaps are skipped from then on
      final done = s.netPaidToA;
      accrueSwaps(r.w);
      expect(s.netPaidToA, done);
    });
    test('FX forward pays only at maturity', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'FX_FORWARD',
        partyAAccountId: r.a,
        notional: 110000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      accrueSwaps(r.w);
      expect(s.netPaidToA, 0);
      r.w.instruments['FX:EUR']!.referencePrice = 1.3;
      r.w.tick = s.maturityTick;
      accrueSwaps(r.w);
      final units = 110000 / s.strikeRate;
      expect(s.netPaidToA, closeTo(units * (1.3 - s.strikeRate), 1e-9));
      expect(s.status, 'MATURED');
    });
    test('IRS final flow is zero; missing accounts are skipped', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000,
        years: 1,
      );
      r.w.tick = s.maturityTick;
      accrueSwaps(r.w);
      expect(s.status, 'MATURED');
      final orphan = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000,
        years: 1,
      );
      r.w.accounts.remove(r.bank);
      accrueSwaps(r.w);
      expect(orphan.status, 'ACTIVE');
      expect(orphan.netPaidToA, 0);
    });
  });

  group('swapMtm / swapDv01', () {
    test('IRS mtm and dv01 scale with remaining years', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000000,
        years: 2,
        fixedRate: 0.03,
      );
      expect(swapMtm(r.w, s), closeTo(1000000 * 0.01 * 2, 1e-6));
      expect(swapDv01(r.w, s), closeTo(1000000 * 0.0001 * 2, 1e-9));
      r.w.tick = 3 * ticksPerYear;
      expect(swapDv01(r.w, s), 0);
    });
    test('CCS and FX forward mtm', () {
      final r = instWorld();
      final c = enterSwap(
        r.w,
        kind: 'CCS',
        partyAAccountId: r.a,
        notional: 110000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      r.w.instruments['FX:EUR']!.referencePrice = 1.21;
      expect(swapMtm(r.w, c), closeTo(110000 - 100000 * 1.21, 1e-9));
      expect(swapDv01(r.w, c), 0);
      final f = enterSwap(
        r.w,
        kind: 'FX_FORWARD',
        partyAAccountId: r.a,
        notional: 121000,
        years: 1,
        fxInstrumentId: 'FX:EUR',
      );
      final fwd = fxForwardRate(r.w, 'FX:EUR', 1);
      final units = 121000 / f.strikeRate;
      expect(
        swapMtm(r.w, f),
        closeTo(units * (fwd - f.strikeRate) / 1.04, 1e-9),
      );
    });
    test('inactive swaps are worth zero', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000000,
        years: 1,
        fixedRate: 0.03,
      );
      s.status = 'MATURED';
      expect(swapMtm(r.w, s), 0);
    });
    test('swapMtmForAccount: A long, B short, others zero', () {
      final r = instWorld();
      final s = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 1000000,
        years: 1,
        fixedRate: 0.03,
      );
      final dead = enterSwap(
        r.w,
        kind: 'IRS',
        partyAAccountId: r.a,
        notional: 5,
        years: 1,
      )..status = 'MATURED';
      expect(dead.status, 'MATURED');
      final v = swapMtm(r.w, s);
      expect(swapMtmForAccount(r.w, r.a), closeTo(v, 1e-12));
      expect(swapMtmForAccount(r.w, r.bank), closeTo(-v, 1e-12));
      expect(swapMtmForAccount(r.w, r.b), 0);
    });
  });

  test('unknown swap kinds are rejected with StateError', () {
    final r = instWorld();
    final s = enterSwap(
      r.w,
      kind: 'IRS',
      partyAAccountId: r.a,
      notional: 1000,
      years: 1,
    )..kind = 'BOGUS';
    expect(() => accrueSwaps(r.w), throwsStateError);
    expect(() => swapMtm(r.w, s), throwsStateError);
  });
}
