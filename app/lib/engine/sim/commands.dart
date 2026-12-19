/// Player command layer: the single entry point the GUI uses to act on the
/// world. Every command is plain data (so it can be logged/replayed) and
/// dispatch returns a result object instead of throwing.
library;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/actions.dart';
import 'package:margin_call/engine/instruments/cds.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/instruments/credit.dart';
import 'package:margin_call/engine/instruments/etf.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/instruments/real_estate.dart';
import 'package:margin_call/engine/instruments/swaps.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/sim/commands_part2.dart';

export 'package:margin_call/engine/sim/commands_part2.dart';

/// Execute a command on behalf of an entity (default: the player).
CommandResult dispatch(WorldState w, Command cmd, [String? actorEntityId]) {
  try {
    return CommandOk(_execute(w, cmd, actorEntityId ?? w.playerEntityId));
  } on EngineError catch (e) {
    return CommandErr(e.message, e.code);
  } on Object catch (e) {
    return CommandErr(_errorMessage(e), 'INTERNAL');
  }
}

/// JS `e instanceof Error ? e.message : String(e)`.
String _errorMessage(Object e) {
  if (e is Exception) {
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }
  if (e is ArgumentError) return '${e.message}';
  if (e is StateError) return e.message;
  return e.toString();
}

String _ownAccount(WorldState w, String actor, [String? accountId]) {
  final id = accountId ?? getEntity(w, actor).accountId;
  final acct = w.accounts[id];
  if (acct == null) throw EngineError('NO_ACCOUNT', 'Unknown account $id');
  if (acct.ownerId != actor) {
    final owner = w.entities[acct.ownerId];
    // Controlled-company accounts are checked by the corporate layer; trading
    // needs direct ownership or control.
    final companyId = owner?.companyId;
    if (companyId == null || companyId.isEmpty) {
      throw EngineError('NOT_YOUR_ACCOUNT', 'You cannot trade this account');
    }
  }
  return id;
}

Object? _execute(WorldState w, Command cmd, String actor) {
  switch (cmd) {
    case OrderCommand(:final order):
      final req = order.withAccount(_ownAccount(w, actor, order.accountId));
      return submitOrder(w, req);
    case TradeOptionCommand():
      final sid = seriesId(
        cmd.underlyingId,
        cmd.optionType,
        cmd.strike,
        cmd.expiryTick,
      );
      if (w.options[sid] == null) {
        listOptionSeries(w, cmd.underlyingId, [cmd.strike], [cmd.expiryTick], [
          cmd.optionType,
        ]);
      }
      return tradeOption(
        w,
        _ownAccount(w, actor, cmd.accountId),
        sid,
        cmd.side,
        cmd.contracts,
      );
    case BuyCdsCommand():
      return buyCds(
        w,
        buyerAccountId: _ownAccount(w, actor, cmd.accountId),
        referenceCompanyId: cmd.referenceCompanyId,
        notional: cmd.notional,
        years: cmd.years,
      );
    case EnterSwapCommand():
      return enterSwap(
        w,
        kind: cmd.kind,
        partyAAccountId: _ownAccount(w, actor, cmd.accountId),
        notional: cmd.notional,
        years: cmd.years,
        economyId: cmd.economyId,
        fxInstrumentId: cmd.fxInstrumentId,
        fixedRate: cmd.fixedRate,
      );
    case BorrowCommand():
      return originateLoan(
        w,
        kind: 'CREDIT_LINE',
        lenderAccountId: cmd.lenderAccountId,
        borrowerAccountId: _ownAccount(w, actor, cmd.accountId),
        principal: cmd.principal,
        rateType: 'VARIABLE',
        spread: cmd.spread ?? 0.03,
        years: cmd.years ?? 1,
        seniority: cmd.seniority ?? 'SENIOR',
      );
    case RepayLoanCommand():
      return repayLoan(w, cmd.loanId, cmd.amount);
    case BuyPropertyCommand():
      return buyProperty(
        w,
        _ownAccount(w, actor, cmd.accountId),
        cmd.economyId,
        cmd.units,
      );
    case LeaseStorageCommand():
      leaseStorage(
        w,
        _ownAccount(w, actor, cmd.accountId),
        cmd.commodityId,
        cmd.capacity,
      );
      return null;
    case EtfCreateCommand():
      return createEtfUnits(
        w,
        _ownAccount(w, actor, cmd.accountId),
        cmd.etfId,
        cmd.units,
        true,
      );
    case EtfRedeemCommand():
      return redeemEtfUnits(
        w,
        _ownAccount(w, actor, cmd.accountId),
        cmd.etfId,
        cmd.units,
        true,
      );
    case IncorporateCommand():
      return incorporate(
        w,
        actor,
        IncorporateOpts(
          ownerAccountId: _ownAccount(w, actor, cmd.accountId),
          name: cmd.name,
          ticker: cmd.ticker,
          jurisdiction: cmd.jurisdiction,
          kind: cmd.kind ?? 'SHELL',
          initialCapital: cmd.initialCapital,
          shares: cmd.shares,
        ),
      );
    case SetDividendCommand():
      return setDividend(
        w,
        actor,
        cmd.companyId,
        cmd.dps,
        cmd.special ?? false,
      );
    case IssueDebtCommand():
      return issueDebt(
        w,
        actor,
        IssueDebtOpts(
          companyId: cmd.companyId,
          amount: cmd.amount,
          form: cmd.form,
          years: cmd.years,
          lenderAccountId: cmd.lenderAccountId,
          spread: cmd.spread,
          couponRate: cmd.couponRate,
          kind: cmd.kind,
        ),
      );
    case TenderOfferCommand():
      return tenderOffer(
        w,
        actor,
        bidderAccountId: _ownAccount(w, actor, cmd.accountId),
        targetCompanyId: cmd.targetCompanyId,
        price: cmd.price,
        maxShares: cmd.maxShares,
      );
    case StripAssetsCommand():
      return stripAssets(w, actor, cmd.companyId, cmd.fraction);
    case LeveragedMergerCommand():
      return leveragedMerger(w, actor, cmd.shellCompanyId, cmd.targetCompanyId);
    case TransferCashCommand():
      return transferCash(
        w,
        actor,
        cmd.fromAccountId,
        cmd.toAccountId,
        cmd.amount,
      );
  }
}
