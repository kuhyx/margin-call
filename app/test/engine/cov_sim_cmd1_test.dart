// Coverage tests: trading commands through dispatch().
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/sim/commands.dart';

import 'cov_sim_world.dart';

void main() {
  group('ORDER commands', () {
    test('every loose order kind builds the matching request', () {
      final w = cmdWorld();
      const eq = 'EQ:ACME';
      final market = dispatch(
        w,
        const OrderCommand(
          MarketOrderLoose(instrumentId: eq, side: 'BUY', qty: 10, tag: 't'),
        ),
      );
      final mres = ok(market)! as OrderResult;
      expect(mres.status, 'FILLED');
      expect(w.accounts[player]!.positions[eq]!.qty, 10);
      expect(w.accounts[player]!.cash, lessThan(10000000));

      final limit =
          ok(
                dispatch(
                  w,
                  const OrderCommand(
                    LimitOrderLoose(
                      instrumentId: eq,
                      side: 'BUY',
                      qty: 5,
                      price: 9.0,
                      postOnly: true,
                      tag: 'x',
                    ),
                  ),
                ),
              )!
              as OrderResult;
      expect(limit.status, 'RESTING');
      expect(limit.filledQty, 0);

      final iceberg =
          ok(
                dispatch(
                  w,
                  const OrderCommand(
                    IcebergOrderLoose(
                      instrumentId: eq,
                      side: 'BUY',
                      qty: 40,
                      price: 8.9,
                      displaySize: 10,
                      tag: 'i',
                    ),
                  ),
                ),
              )!
              as OrderResult;
      expect(iceberg.status, 'RESTING');

      final stop =
          ok(
                dispatch(
                  w,
                  const OrderCommand(
                    StopLossOrderLoose(
                      instrumentId: eq,
                      side: 'SELL',
                      qty: 5,
                      stopPrice: 8,
                      limitPrice: 7.5,
                      tag: 's',
                    ),
                  ),
                ),
              )!
              as OrderResult;
      expect(stop.status, isNotEmpty);
      expect(w.books[eq]!.stops, isNotEmpty);

      final cancel =
          ok(
                dispatch(
                  w,
                  OrderCommand(
                    CancelOrderLoose(instrumentId: eq, orderId: limit.orderId),
                  ),
                ),
              )!
              as OrderResult;
      expect(cancel.status, 'CANCELLED');
    });

    test('loose order types and accounts', () {
      const orders = <OrderRequestLoose>[
        LimitOrderLoose(instrumentId: 'a', side: 'BUY', qty: 1, price: 1),
        MarketOrderLoose(instrumentId: 'a', side: 'BUY', qty: 1),
        StopLossOrderLoose(
          instrumentId: 'a',
          side: 'BUY',
          qty: 1,
          stopPrice: 1,
        ),
        IcebergOrderLoose(
          instrumentId: 'a',
          side: 'BUY',
          qty: 1,
          price: 1,
          displaySize: 1,
        ),
        CancelOrderLoose(instrumentId: 'a', orderId: 'o'),
      ];
      expect(orders.map((o) => o.type), [
        'LIMIT',
        'MARKET',
        'STOP_LOSS',
        'ICEBERG',
        'CANCEL',
      ]);
      for (final o in orders) {
        expect(o.withAccount('ACC:Z').accountId, 'ACC:Z');
        expect(o.withAccount('ACC:Z').type, o.type);
      }
      expect(
        const OrderCommand(
          MarketOrderLoose(instrumentId: 'a', side: 'BUY', qty: 1),
        ).type,
        'ORDER',
      );
    });

    test('account ownership rules', () {
      final w = cmdWorld();
      const o = MarketOrderLoose(instrumentId: 'EQ:ACME', side: 'BUY', qty: 1);
      // Unknown account.
      err(
        dispatch(
          w,
          const OrderCommand(
            MarketOrderLoose(
              instrumentId: 'EQ:ACME',
              side: 'BUY',
              qty: 1,
              accountId: 'ACC:NOPE',
            ),
          ),
        ),
        'NO_ACCOUNT',
      );
      // Someone else's (non-company) account.
      err(
        dispatch(
          w,
          const OrderCommand(
            MarketOrderLoose(
              instrumentId: 'EQ:ACME',
              side: 'BUY',
              qty: 1,
              accountId: other,
            ),
          ),
        ),
        'NOT_YOUR_ACCOUNT',
      );
      // The actor's own default account works for another actor too.
      ok(dispatch(w, const OrderCommand(o), 'ENT:OTHER'));
      expect(w.accounts[other]!.positions['EQ:ACME']!.qty, 1);
      // A company-owned account is allowed (corporate layer checks control).
      ok(
        dispatch(
          w,
          const OrderCommand(
            MarketOrderLoose(
              instrumentId: 'EQ:ACME',
              side: 'BUY',
              qty: 1,
              accountId: 'ACC:TGT',
            ),
          ),
        ),
      );
      // Unknown actor entity.
      err(dispatch(w, const OrderCommand(o), 'ENT:GHOST'), 'NO_ENTITY');
    });

    test('engine failures surface as error results', () {
      final w = cmdWorld();
      final r = dispatch(
        w,
        const OrderCommand(
          MarketOrderLoose(instrumentId: 'EQ:NOPE', side: 'BUY', qty: 1),
        ),
      );
      expect(r, isA<CommandErr>());
    });
  });

  group('derivative and credit commands', () {
    test(
      'TRADE_OPTION lists the series on demand and trades vs the dealer',
      () {
        final w = getScenario('gamma-squeeze-2021')!.build();
        const cmd = TradeOptionCommand(
          underlyingId: 'EQ:GME',
          optionType: 'CALL',
          strike: 25,
          expiryTick: 200,
          side: 'BUY',
          contracts: 3,
        );
        expect(cmd.type, 'TRADE_OPTION');
        expect(w.options, isEmpty);
        final r = ok(dispatch(w, cmd))! as OptionTradeResult;
        expect(r.ok, isTrue);
        expect(r.contracts, 3);
        expect(w.options.length, 1);
        expect(w.accounts[player]!.options.values.single.qty, 3);
        // Second call reuses the listed series.
        ok(dispatch(w, cmd));
        expect(w.options.length, 1);
        expect(w.accounts[player]!.options.values.single.qty, 6);
      },
    );

    test('TRADE_OPTION on an expired series reports not-ok inside Ok', () {
      final w = getScenario('gamma-squeeze-2021')!.build();
      final r =
          ok(
                dispatch(
                  w,
                  const TradeOptionCommand(
                    underlyingId: 'EQ:GME',
                    optionType: 'PUT',
                    strike: 20,
                    expiryTick: 0,
                    side: 'SELL',
                    contracts: 1,
                  ),
                ),
              )!
              as OptionTradeResult;
      expect(r.ok, isFalse);
      expect(r.reason, 'Series expired');
    });

    test('non-Exception throwables become INTERNAL with their text', () {
      final w = cmdWorld();
      final e = err(
        dispatch(
          w,
          const BuyCdsCommand(
            referenceCompanyId: 'TGT',
            notional: 1,
            years: double.nan,
          ),
        ),
        'INTERNAL',
      );
      expect(e.error, contains('Unsupported'));
      expect(w.cds, isEmpty);
    });

    test('BUY_CDS success and failures', () {
      final w = cmdWorld();
      const cmd = BuyCdsCommand(
        referenceCompanyId: 'TGT',
        notional: 1e6,
        years: 2,
      );
      expect(cmd.type, 'BUY_CDS');
      final c = ok(dispatch(w, cmd))! as CdsContract;
      expect(c.buyerAccountId, player);
      expect(c.sellerAccountId, 'ACC:BANK');
      expect(w.cds[c.id], same(c));
      err(
        dispatch(
          w,
          const BuyCdsCommand(
            referenceCompanyId: 'BANK',
            notional: 1,
            years: 1,
          ),
        ),
        'WRONG_WAY',
      );
      w.companies['TGT']!.status = 'BANKRUPT';
      err(dispatch(w, cmd), 'REF_DEFAULTED');
      err(
        dispatch(
          w,
          const BuyCdsCommand(
            referenceCompanyId: 'NOPE',
            notional: 1,
            years: 1,
          ),
        ),
        'NO_COMPANY',
      );
    });

    test('ENTER_SWAP kinds and errors', () {
      final w = cmdWorld();
      final irs =
          ok(
                dispatch(
                  w,
                  const EnterSwapCommand(
                    kind: 'IRS',
                    notional: 1e6,
                    years: 1,
                    economyId: 'US',
                    fixedRate: 0.05,
                  ),
                ),
              )!
              as SwapContract;
      expect(irs.fixedRate, 0.05);
      expect(irs.partyAAccountId, player);
      expect(irs.partyBAccountId, 'ACC:BANK');
      final fwd =
          ok(
                dispatch(
                  w,
                  const EnterSwapCommand(
                    kind: 'FX_FORWARD',
                    notional: 1e6,
                    years: 1,
                    fxInstrumentId: 'FX:GBP',
                  ),
                ),
              )!
              as SwapContract;
      expect(fwd.economyId, 'UK');
      err(
        dispatch(w, const EnterSwapCommand(kind: 'CCS', notional: 1, years: 1)),
        'NEED_FX',
      );
      err(
        dispatch(
          w,
          const EnterSwapCommand(
            kind: 'CCS',
            notional: 1,
            years: 1,
            fxInstrumentId: 'EQ:ACME',
          ),
        ),
        'NOT_FX',
      );
      expect(
        const EnterSwapCommand(kind: 'IRS', notional: 1, years: 1).type,
        'ENTER_SWAP',
      );
    });

    test('BORROW / REPAY_LOAN', () {
      final w = cmdWorld();
      const cmd = BorrowCommand(lenderAccountId: 'ACC:BANK', principal: 1e6);
      expect(cmd.type, 'BORROW');
      final cash0 = w.accounts[player]!.cash;
      final loan = ok(dispatch(w, cmd))! as Loan;
      expect(loan.kind, 'CREDIT_LINE');
      expect(loan.spread, 0.03);
      expect(loan.seniority, 'SENIOR');
      expect(loan.rateType, 'VARIABLE');
      expect(w.accounts[player]!.cash, cash0 + 1e6);
      final custom =
          ok(
                dispatch(
                  w,
                  const BorrowCommand(
                    lenderAccountId: 'ACC:BANK',
                    principal: 5e5,
                    spread: 0.07,
                    years: 2,
                    seniority: 'JUNIOR',
                  ),
                ),
              )!
              as Loan;
      expect((custom.spread, custom.seniority), (0.07, 'JUNIOR'));
      err(
        dispatch(
          w,
          const BorrowCommand(lenderAccountId: 'ACC:BANK', principal: 0),
        ),
        'BAD_LOAN',
      );
      const rep = RepayLoanCommand(loanId: 'x', amount: 1);
      expect(rep.type, 'REPAY_LOAN');
      final paid = ok(
        dispatch(w, RepayLoanCommand(loanId: loan.id, amount: 4e5)),
      );
      expect(paid, 4e5);
      expect(loan.principal, 6e5);
      ok(dispatch(w, RepayLoanCommand(loanId: loan.id)));
      expect(loan.status, isNot('ACTIVE'));
      err(dispatch(w, RepayLoanCommand(loanId: loan.id)), 'NO_LOAN');
    });
  });

  group('asset commands', () {
    test('BUY_PROPERTY and INTERNAL state errors', () {
      final w = cmdWorld();
      const cmd = BuyPropertyCommand(economyId: 'US', units: 2);
      expect(cmd.type, 'BUY_PROPERTY');
      final cost = ok(dispatch(w, cmd))! as double;
      expect(cost, closeTo(2 * 100 * 1.06, 1e-9));
      expect(w.accounts[player]!.properties['US'], 2);
      final e = err(
        dispatch(w, const BuyPropertyCommand(economyId: 'ZZ', units: 1)),
        'INTERNAL',
      );
      expect(e.error, 'No property market in ZZ');
      final e2 = err(
        dispatch(w, const BuyPropertyCommand(economyId: 'US', units: -9)),
        'INTERNAL',
      );
      expect(e2.error, 'Cannot sell more property than held');
      ok(dispatch(w, const BuyPropertyCommand(economyId: 'US', units: -2)));
      expect(w.accounts[player]!.properties, isEmpty);
    });

    test('LEASE_STORAGE returns null; unknown commodity is INTERNAL', () {
      final w = cmdWorld();
      const cmd = LeaseStorageCommand(commodityId: 'OIL', capacity: 100);
      expect(cmd.type, 'LEASE_STORAGE');
      expect(ok(dispatch(w, cmd)), isNull);
      expect(w.accounts[player]!.storage['OIL']!.capacity, 100);
      final e = err(
        dispatch(w, const LeaseStorageCommand(commodityId: 'GAS', capacity: 1)),
        'INTERNAL',
      );
      expect(e.error, 'Unknown commodity GAS');
    });

    test('ETF_CREATE / ETF_REDEEM', () {
      final w = cmdWorld();
      const create = EtfCreateCommand(etfId: 'ETF:X', units: 150);
      expect(create.type, 'ETF_CREATE');
      expect(
        const EtfRedeemCommand(etfId: 'ETF:X', units: 1).type,
        'ETF_REDEEM',
      );
      final n = ok(dispatch(w, create));
      expect(n, 100);
      final acct = w.accounts[player]!;
      expect(acct.positions['ETF:X']!.qty, 100);
      expect(acct.positions['EQ:ACME']!.qty, closeTo(0, 1e-9));
      final etf = w.instruments['ETF:X']! as EtfInstrument;
      expect(etf.unitsOutstanding, 100);
      final back = ok(
        dispatch(w, const EtfRedeemCommand(etfId: 'ETF:X', units: 100)),
      );
      expect(back, 100);
      expect(etf.unitsOutstanding, 0);
      err(
        dispatch(w, const EtfCreateCommand(etfId: 'EQ:ACME', units: 1)),
        'NOT_ETF',
      );
      err(
        dispatch(w, const EtfRedeemCommand(etfId: 'EQ:ACME', units: 1)),
        'NOT_ETF',
      );
    });
  });
}
