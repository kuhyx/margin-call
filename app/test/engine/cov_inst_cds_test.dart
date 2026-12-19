import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/scenarios/builder.dart';

import 'cov_inst_world.dart';

void main() {
  CdsContract mk(InstWorld r, {String? seller, double notional = 1000000}) =>
      buyCds(
        r.w,
        buyerAccountId: r.a,
        referenceCompanyId: 'ACME',
        notional: notional,
        years: 1,
        sellerAccountId: seller,
      );

  group('quotes and dealer', () {
    test('quote by rating; 10000bp when inactive or unknown', () {
      final r = instWorld();
      expect(cdsQuoteBps(r.w, 'ACME'), 60);
      r.w.companies['ACME']!.rating = 'BB';
      expect(cdsQuoteBps(r.w, 'ACME'), 280);
      expect(cdsQuoteBps(r.w, 'NOPE'), 10000);
      r.w.companies['ACME']!.status = 'BANKRUPT';
      expect(cdsQuoteBps(r.w, 'ACME'), 10000);
    });
    test('dealer: insurer first, then bank, else null', () {
      final r = instWorld();
      expect(cdsDealerAccountId(r.w), r.bank);
      final ins = addCompany(
        r.w,
        CompanyOpts(
          id: 'INS',
          name: 'Ins',
          ticker: 'INS',
          kind: 'INSURER',
          economyId: 'US',
          shares: 100,
          price: 10,
          cash: 1000,
        ),
      );
      expect(cdsDealerAccountId(r.w), ins.accountId);
      ins.status = 'BANKRUPT';
      expect(cdsDealerAccountId(r.w), r.bank);
      r.w.companies['BANK']!.status = 'BANKRUPT';
      expect(cdsDealerAccountId(r.w), isNull);
    });
  });

  group('buyCds', () {
    test('writes a contract at the quoted spread with the dealer', () {
      final r = instWorld();
      final c = mk(r);
      expect(c.spreadBps, 60);
      expect(c.sellerAccountId, r.bank);
      expect(c.maturityTick, ticksPerYear);
      expect(c.status, 'ACTIVE');
      expect(r.w.cds[c.id], same(c));
    });
    test('error codes', () {
      final r = instWorld();
      expect(() => mk(r, seller: r.a), throwsCode('SELF_CDS'));
      final acme = r.w.companies['ACME']!;
      expect(() => mk(r, seller: acme.accountId), throwsCode('WRONG_WAY'));
      r.w.companies['BANK']!.status = 'BANKRUPT';
      expect(() => mk(r), throwsCode('NO_CDS_DEALER'));
      acme.status = 'BANKRUPT';
      expect(() => mk(r, seller: r.b), throwsCode('REF_DEFAULTED'));
    });
  });

  group('accrueCdsPremiums', () {
    test('buyer pays notional * bps per tick; expiry at maturity', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      accrueCdsPremiums(r.w);
      final prem = 1000000 * 60 / 10000 / ticksPerYear;
      expect(r.w.accounts[r.a]!.cash, closeTo(1000000 - prem, 1e-9));
      expect(r.w.accounts[r.b]!.cash, closeTo(1000000 + prem, 1e-9));
      expect(c.premiumPaid, closeTo(prem, 1e-12));
      r.w.tick = c.maturityTick;
      accrueCdsPremiums(r.w);
      expect(c.status, 'EXPIRED');
      expect(c.premiumPaid, closeTo(prem, 1e-12));
      accrueCdsPremiums(r.w);
      expect(c.premiumPaid, closeTo(prem, 1e-12));
    });
    test('missing counterparty accounts are skipped', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      r.w.accounts.remove(r.b);
      accrueCdsPremiums(r.w);
      expect(c.premiumPaid, 0);
    });
  });

  group('triggerCds', () {
    test('pays par minus recovery, flags naked protection', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      final other = mk(r, seller: r.b); // different contract, same ref
      final unrelated = buyCds(
        r.w,
        buyerAccountId: r.a,
        referenceCompanyId: 'BANK',
        notional: 5,
        years: 1,
        sellerAccountId: r.b,
      );
      final total = triggerCds(r.w, 'ACME', 0.4);
      expect(total, closeTo(1200000, 1e-6));
      expect(c.status, 'TRIGGERED');
      expect(c.recoveryRate, 0.4);
      expect(c.payout, closeTo(600000, 1e-6));
      expect(other.status, 'TRIGGERED');
      expect(unrelated.status, 'ACTIVE');
      expect(r.w.accounts[r.a]!.cash, closeTo(2200000, 1e-6));
      expect(r.w.accounts[r.b]!.cash, closeTo(-200000, 1e-6));
      expect(
        r.w.accounts[r.a]!.stats.cdsPayoutsReceived,
        closeTo(1200000, 1e-6),
      );
      expect(r.w.counters.cdsPayouts, 2);
      expect(r.w.counters.cdsPayoutNotional, closeTo(1200000, 1e-6));
      final ev = r.w.events.last;
      expect(ev.type, 'CDS_PAYOUT');
      expect(ev.severity, 'critical');
      expect(ev.data['naked'], true);
      expect(
        ev.headline,
        'CDS on Acme pays 600000 (par − 40% recovery) to NAKED protection holder',
      );
    });
    test('hedged buyers (bond or loan holders) are not naked', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      mk(r, seller: r.b);
      addBond(r.w, 'BOND:ACME', acme.accountId);
      giveUnits(r.w, r.a, 'BOND:ACME', 10, 100);
      triggerCds(r.w, 'ACME', 0.5);
      expect(r.w.events.last.data['naked'], false);
      expect(r.w.events.last.headline, isNot(contains('NAKED')));
    });
    test('seller already bankrupt or missing: worthless, no payout', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      r.w.accounts[r.b]!.status = 'BANKRUPT';
      expect(triggerCds(r.w, 'ACME', 0.4), 0);
      expect(c.status, 'TRIGGERED');
      expect(c.payout, 0);
      expect(r.w.events.last.severity, 'warn');
      expect(r.w.events.last.headline, contains('worthless'));
      expect(r.w.counters.cdsPayouts, 0);
      final c2 = mk(r, seller: r.bank);
      r.w.accounts.remove(r.bank);
      triggerCds(r.w, 'ACME', 0.4);
      expect(c2.status, 'TRIGGERED');
      expect(c2.payout, 0);
    });
  });

  group('holdsReferenceDebt', () {
    test('bond positions need qty > 0 of the right issuer', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      expect(holdsReferenceDebt(r.w, 'NOPE', 'ACME'), isFalse);
      expect(holdsReferenceDebt(r.w, r.a, 'NOPE'), isFalse);
      addBond(r.w, 'B1', acme.accountId);
      addBond(r.w, 'B2', r.b);
      giveUnits(r.w, r.a, 'EQ:ACME', 100, 10);
      giveUnits(r.w, r.a, 'B2', 5, 100);
      giveUnits(r.w, r.a, 'B1', -5, 100);
      expect(holdsReferenceDebt(r.w, r.a, 'ACME'), isFalse);
      giveUnits(r.w, r.a, 'B1', 5, 100);
      expect(holdsReferenceDebt(r.w, r.a, 'ACME'), isTrue);
    });
    test('loans to the reference company count', () {
      final r = instWorld();
      final acme = r.w.companies['ACME']!;
      originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: r.a,
        principal: 10,
      );
      expect(holdsReferenceDebt(r.w, r.b, 'ACME'), isFalse);
      originateLoan(
        r.w,
        kind: 'COMMERCIAL',
        lenderAccountId: r.b,
        borrowerAccountId: acme.accountId,
        principal: 10,
      );
      expect(holdsReferenceDebt(r.w, r.b, 'ACME'), isTrue);
      expect(holdsReferenceDebt(r.w, r.a, 'ACME'), isFalse);
    });
  });

  group('cdsMtm', () {
    test('widening spreads give the buyer a positive, capped value', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      expect(cdsMtm(r.w, c), 0);
      r.w.companies['ACME']!.rating = 'B'; // 520 bp
      final pd = 0.052;
      expect(
        cdsMtm(r.w, c),
        closeTo((460 / 10000) * 1000000 * (1 - pd / 2), 1e-6),
      );
      r.w.companies['ACME']!.rating = 'CCC';
      final v = cdsMtm(r.w, c);
      expect(v, closeTo((940 / 10000) * 1000000 * (1 - 0.1 / 2), 1e-6));
      // defaulted reference => 10000bp, pd = 1
      r.w.companies['ACME']!.status = 'BANKRUPT';
      expect(cdsMtm(r.w, c), closeTo(0.994 * 1000000 * 0.5, 1e-6));
      // cap at 95% of notional for longer tenors
      c.maturityTick = 5 * ticksPerYear;
      expect(cdsMtm(r.w, c), closeTo(950000, 1e-9));
      c.status = 'TRIGGERED';
      expect(cdsMtm(r.w, c), 0);
    });
    test('account aggregation: buyer +, seller -, others 0', () {
      final r = instWorld();
      final c = mk(r, seller: r.b);
      final done = mk(r, seller: r.b)..status = 'EXPIRED';
      expect(done.status, 'EXPIRED');
      r.w.companies['ACME']!.rating = 'B';
      final v = cdsMtm(r.w, c);
      expect(v, greaterThan(0));
      expect(cdsMtmForAccount(r.w, r.a), closeTo(v, 1e-9));
      expect(cdsMtmForAccount(r.w, r.b), closeTo(-v, 1e-9));
      expect(cdsMtmForAccount(r.w, r.bank), 0);
    });
  });
}
