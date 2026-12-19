// Coverage tests: corporate commands through dispatch().
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/scenarios/builder.dart';
import 'package:margin_call/engine/sim/commands.dart';

import 'cov_sim_world.dart';

Company incorp(WorldState w, String ticker, [double capital = 1000000]) {
  return ok(
        dispatch(
          w,
          IncorporateCommand(
            name: 'Co $ticker',
            ticker: ticker,
            jurisdiction: 'ONSHORE_HIGH_TAX',
            initialCapital: capital,
          ),
        ),
      )!
      as Company;
}

void main() {
  group('INCORPORATE', () {
    test('defaults to a SHELL owned by the actor', () {
      final w = cmdWorld();
      final c = incorp(w, 'SH1');
      expect(c.kind, 'SHELL');
      expect(c.sharesOutstanding, 1000000);
      expect(c.createdByPlayer, isTrue);
      expect(w.accounts[player]!.cash, 9000000);
      expect(w.accounts[player]!.positions[c.equityId]!.qty, 1000000);
      expect(w.accounts[c.accountId]!.cash, 1000000);
    });

    test('HOLDING with custom share count and a haven jurisdiction', () {
      final w = cmdWorld();
      const cmd = IncorporateCommand(
        name: 'Holdings',
        ticker: 'HLD',
        jurisdiction: 'HOLDING_HAVEN',
        kind: 'HOLDING',
        initialCapital: 2000000,
        shares: 500,
        accountId: player,
      );
      expect(cmd.type, 'INCORPORATE');
      final c = ok(dispatch(w, cmd))! as Company;
      expect(c.kind, 'HOLDING');
      expect(c.sharesOutstanding, 500);
      expect(c.jurisdiction, 'HOLDING_HAVEN');
    });

    test('errors: cash, duplicate ticker, foreign account', () {
      final w = cmdWorld();
      err(
        dispatch(
          w,
          const IncorporateCommand(
            name: 'Big',
            ticker: 'BIG',
            jurisdiction: 'ONSHORE_HIGH_TAX',
            initialCapital: 1e12,
          ),
        ),
        'NO_CASH',
      );
      incorp(w, 'DUP');
      err(
        dispatch(
          w,
          const IncorporateCommand(
            name: 'Again',
            ticker: 'DUP',
            jurisdiction: 'ONSHORE_HIGH_TAX',
            initialCapital: 1,
          ),
        ),
        'DUP_TICKER',
      );
      err(
        dispatch(
          w,
          const IncorporateCommand(
            name: 'X',
            ticker: 'XXX',
            jurisdiction: 'ONSHORE_HIGH_TAX',
            initialCapital: 1,
            accountId: other,
          ),
        ),
        'NOT_YOUR_ACCOUNT',
      );
    });
  });

  group('dividends and debt', () {
    test('SET_DIVIDEND regular, special and error paths', () {
      final w = cmdWorld();
      final c = incorp(w, 'DIV', 2000000);
      const reg = SetDividendCommand(companyId: 'x', dps: 1);
      expect(reg.type, 'SET_DIVIDEND');
      expect(ok(dispatch(w, SetDividendCommand(companyId: c.id, dps: 0.5))), 0);
      expect(c.dividendPerShare, 0.5);
      final paid =
          ok(
                dispatch(
                  w,
                  SetDividendCommand(companyId: c.id, dps: 0.25, special: true),
                ),
              )!
              as double;
      expect(paid, closeTo(0.25 * 1000000, 1e-6));
      expect(c.dividendPerShare, 0.5);
      expect(
        ok(
          dispatch(
            w,
            SetDividendCommand(companyId: c.id, dps: 0.1, special: false),
          ),
        ),
        0,
      );
      err(dispatch(w, SetDividendCommand(companyId: c.id, dps: -1)), 'BAD_DPS');
      err(
        dispatch(w, const SetDividendCommand(companyId: 'ACME', dps: 1)),
        'NO_CONTROL',
      );
      c.status = 'BANKRUPT';
      err(dispatch(w, SetDividendCommand(companyId: c.id, dps: 1)), 'INACTIVE');
    });

    test('ISSUE_DEBT as a loan (default and explicit lender) and a bond', () {
      final w = cmdWorld();
      final c = incorp(w, 'DBT', 2000000);
      const x = IssueDebtCommand(
        companyId: 'x',
        amount: 1,
        form: 'LOAN',
        years: 1,
      );
      expect(x.type, 'ISSUE_DEBT');
      final id =
          ok(
                dispatch(
                  w,
                  IssueDebtCommand(
                    companyId: c.id,
                    amount: 1e6,
                    form: 'LOAN',
                    years: 3,
                  ),
                ),
              )!
              as String;
      expect(w.loans[id]!.kind, 'COMMERCIAL');
      expect(w.loans[id]!.lenderAccountId, 'ACC:BANK');
      expect(w.loans[id]!.borrowerAccountId, c.accountId);
      final id2 =
          ok(
                dispatch(
                  w,
                  IssueDebtCommand(
                    companyId: c.id,
                    amount: 5e5,
                    form: 'LOAN',
                    years: 3,
                    lenderAccountId: other,
                    spread: 0.06,
                    kind: 'LBO',
                  ),
                ),
              )!
              as String;
      expect(w.loans[id2]!.kind, 'LBO');
      expect(w.loans[id2]!.lenderAccountId, other);
      expect(w.loans[id2]!.spread, 0.06);
      final bond =
          ok(
                dispatch(
                  w,
                  IssueDebtCommand(
                    companyId: c.id,
                    amount: 1e6,
                    form: 'BOND',
                    years: 5,
                    couponRate: 0.07,
                  ),
                ),
              )!
              as String;
      expect(w.instruments[bond], isA<BondInstrument>());
      err(
        dispatch(
          w,
          const IssueDebtCommand(
            companyId: 'ACME',
            amount: 1,
            form: 'LOAN',
            years: 1,
          ),
        ),
        'NO_CONTROL',
      );
    });
  });

  group('takeover commands', () {
    test('tender -> merger -> strip, and their failure codes', () {
      final w = cmdWorld();
      final shell = incorp(w, 'RAID', 7000000);
      giveUnits(w, player, 'EQ:TGT', 600000);
      err(
        dispatch(
          w,
          LeveragedMergerCommand(
            shellCompanyId: shell.id,
            targetCompanyId: shell.id,
          ),
        ),
        'SAME',
      );
      err(
        dispatch(
          w,
          LeveragedMergerCommand(
            shellCompanyId: shell.id,
            targetCompanyId: 'TGT',
          ),
        ),
        'NEED_MAJORITY',
      );
      final loan =
          ok(
                dispatch(
                  w,
                  IssueDebtCommand(
                    companyId: shell.id,
                    amount: 30000000,
                    form: 'LOAN',
                    years: 7,
                    kind: 'LBO',
                    spread: 0.05,
                  ),
                ),
              )!
              as String;
      const t = TenderOfferCommand(
        targetCompanyId: 'TGT',
        price: 30,
        maxShares: 1000000,
        accountId: 'x',
      );
      expect(t.type, 'TENDER_OFFER');
      final tr =
          ok(
                dispatch(
                  w,
                  TenderOfferCommand(
                    targetCompanyId: 'TGT',
                    price: 30,
                    maxShares: 1000000,
                    accountId: shell.accountId,
                  ),
                ),
              )!
              as TenderResult;
      expect(tr.controlAchieved, isTrue);
      expect(tr.sharesAcquired, greaterThan(500000));
      err(
        dispatch(
          w,
          TenderOfferCommand(
            targetCompanyId: 'ACME',
            price: 30,
            maxShares: 1,
            accountId: 'ACC:ACME',
          ),
        ),
        'NOT_YOUR_ACCOUNT',
      );
      w.companies['ACME']!.status = 'BANKRUPT';
      err(
        dispatch(
          w,
          TenderOfferCommand(
            targetCompanyId: 'ACME',
            price: 30,
            maxShares: 1,
            accountId: shell.accountId,
          ),
        ),
        'INACTIVE',
      );
      final m =
          ok(
                dispatch(
                  w,
                  LeveragedMergerCommand(
                    shellCompanyId: shell.id,
                    targetCompanyId: 'TGT',
                  ),
                ),
              )!
              as MergerResult;
      expect(m.debtTransferred, closeTo(30000000, 0.5));
      expect(w.loans[loan]!.borrowerAccountId, 'ACC:TGT');
      expect(w.companies[shell.id]!.status, 'MERGED');

      const s = StripAssetsCommand(companyId: 'TGT', fraction: 0.5);
      expect(s.type, 'STRIP_ASSETS');
      final assets = w.companies['TGT']!.operatingAssets;
      final cash = ok(dispatch(w, s))! as double;
      expect(cash, greaterThan(0));
      expect(w.companies['TGT']!.operatingAssets, lessThan(assets));
      err(
        dispatch(w, const StripAssetsCommand(companyId: 'BANK', fraction: 0.5)),
        'NO_CONTROL',
      );
      const lm = LeveragedMergerCommand(
        shellCompanyId: 'a',
        targetCompanyId: 'b',
      );
      expect(lm.type, 'LEVERAGED_MERGER');
    });

    test('TRANSFER_CASH moves money and rejects overdrafts', () {
      final w = cmdWorld();
      final c = incorp(w, 'TRF', 1000000);
      const cmd = TransferCashCommand(
        fromAccountId: player,
        toAccountId: other,
        amount: 1,
      );
      expect(cmd.type, 'TRANSFER_CASH');
      final from = w.accounts[player]!.cash;
      final to = w.accounts[c.accountId]!.cash;
      final r =
          ok(
                dispatch(
                  w,
                  TransferCashCommand(
                    fromAccountId: player,
                    toAccountId: c.accountId,
                    amount: 1000,
                  ),
                ),
              )!
              as ({double net, double tax});
      expect(r.net + r.tax, closeTo(1000, 1e-9));
      expect(w.accounts[player]!.cash, from - 1000);
      expect(w.accounts[c.accountId]!.cash, closeTo(to + r.net, 1e-9));
      err(
        dispatch(
          w,
          TransferCashCommand(
            fromAccountId: player,
            toAccountId: c.accountId,
            amount: 1e15,
          ),
        ),
        'NO_CASH',
      );
      err(
        dispatch(
          w,
          const TransferCashCommand(
            fromAccountId: other,
            toAccountId: player,
            amount: 1,
          ),
        ),
        'NOT_YOUR_ACCOUNT',
      );
    });
  });
}
