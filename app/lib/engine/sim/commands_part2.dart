/// Command data types (TS `Command`, `OrderRequestLoose`, `CommandResult`).
/// Every command is plain, immutable data so it can be logged/replayed.
library;

import 'package:margin_call/engine/market/exchange.dart';

/// TS `OrderRequestLoose`: an [OrderRequest] whose `accountId` is optional
/// (defaults to the actor's account). One subclass per [OrderRequest] kind;
/// [withAccount] builds the full request.
sealed class OrderRequestLoose {
  const OrderRequestLoose({required this.instrumentId, this.accountId});

  String get type;
  final String instrumentId;
  final String? accountId;

  OrderRequest withAccount(String accountId);
}

class LimitOrderLoose extends OrderRequestLoose {
  const LimitOrderLoose({
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.price,
    this.tag,
    this.postOnly,
    super.accountId,
  });

  @override
  String get type => 'LIMIT';
  final String side;
  final double qty;
  final double price;
  final String? tag;
  final bool? postOnly;

  @override
  OrderRequest withAccount(String accountId) => LimitOrderRequest(
    accountId: accountId,
    instrumentId: instrumentId,
    side: side,
    qty: qty,
    price: price,
    tag: tag,
    postOnly: postOnly,
  );
}

class MarketOrderLoose extends OrderRequestLoose {
  const MarketOrderLoose({
    required super.instrumentId,
    required this.side,
    required this.qty,
    this.tag,
    super.accountId,
  });

  @override
  String get type => 'MARKET';
  final String side;
  final double qty;
  final String? tag;

  @override
  OrderRequest withAccount(String accountId) => MarketOrderRequest(
    accountId: accountId,
    instrumentId: instrumentId,
    side: side,
    qty: qty,
    tag: tag,
  );
}

class StopLossOrderLoose extends OrderRequestLoose {
  const StopLossOrderLoose({
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.stopPrice,
    this.limitPrice,
    this.tag,
    super.accountId,
  });

  @override
  String get type => 'STOP_LOSS';
  final String side;
  final double qty;
  final double stopPrice;
  final double? limitPrice;
  final String? tag;

  @override
  OrderRequest withAccount(String accountId) => StopLossOrderRequest(
    accountId: accountId,
    instrumentId: instrumentId,
    side: side,
    qty: qty,
    stopPrice: stopPrice,
    limitPrice: limitPrice,
    tag: tag,
  );
}

class IcebergOrderLoose extends OrderRequestLoose {
  const IcebergOrderLoose({
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.price,
    required this.displaySize,
    this.tag,
    super.accountId,
  });

  @override
  String get type => 'ICEBERG';
  final String side;
  final double qty;
  final double price;
  final double displaySize;
  final String? tag;

  @override
  OrderRequest withAccount(String accountId) => IcebergOrderRequest(
    accountId: accountId,
    instrumentId: instrumentId,
    side: side,
    qty: qty,
    price: price,
    displaySize: displaySize,
    tag: tag,
  );
}

class CancelOrderLoose extends OrderRequestLoose {
  const CancelOrderLoose({
    required super.instrumentId,
    required this.orderId,
    super.accountId,
  });

  @override
  String get type => 'CANCEL';
  final String orderId;

  @override
  OrderRequest withAccount(String accountId) => CancelOrderRequest(
    accountId: accountId,
    instrumentId: instrumentId,
    orderId: orderId,
  );
}

/// TS `Command`. `type` returns the TS literal. `accountId` (where present)
/// is optional and defaults to the actor's own account.
sealed class Command {
  const Command();

  String get type;
}

class OrderCommand extends Command {
  const OrderCommand(this.order);

  @override
  String get type => 'ORDER';
  final OrderRequestLoose order;
}

class TradeOptionCommand extends Command {
  const TradeOptionCommand({
    required this.underlyingId,
    required this.optionType,
    required this.strike,
    required this.expiryTick,
    required this.side,
    required this.contracts,
    this.accountId,
  });

  @override
  String get type => 'TRADE_OPTION';
  final String underlyingId;
  final String optionType;
  final double strike;
  final int expiryTick;
  final String side;
  final double contracts;
  final String? accountId;
}

class BuyCdsCommand extends Command {
  const BuyCdsCommand({
    required this.referenceCompanyId,
    required this.notional,
    required this.years,
    this.accountId,
  });

  @override
  String get type => 'BUY_CDS';
  final String referenceCompanyId;
  final double notional;
  final double years;
  final String? accountId;
}

class EnterSwapCommand extends Command {
  const EnterSwapCommand({
    required this.kind,
    required this.notional,
    required this.years,
    this.economyId,
    this.fxInstrumentId,
    this.fixedRate,
    this.accountId,
  });

  @override
  String get type => 'ENTER_SWAP';
  final String kind;
  final double notional;
  final double years;
  final String? economyId;
  final String? fxInstrumentId;
  final double? fixedRate;
  final String? accountId;
}

class BorrowCommand extends Command {
  const BorrowCommand({
    required this.lenderAccountId,
    required this.principal,
    this.spread,
    this.years,
    this.seniority,
    this.accountId,
  });

  @override
  String get type => 'BORROW';
  final String lenderAccountId;
  final double principal;
  final double? spread;
  final double? years;
  final String? seniority;
  final String? accountId;
}

class RepayLoanCommand extends Command {
  const RepayLoanCommand({required this.loanId, this.amount});

  @override
  String get type => 'REPAY_LOAN';
  final String loanId;
  final double? amount;
}

class BuyPropertyCommand extends Command {
  const BuyPropertyCommand({
    required this.economyId,
    required this.units,
    this.accountId,
  });

  @override
  String get type => 'BUY_PROPERTY';
  final String economyId;
  final double units;
  final String? accountId;
}

class LeaseStorageCommand extends Command {
  const LeaseStorageCommand({
    required this.commodityId,
    required this.capacity,
    this.accountId,
  });

  @override
  String get type => 'LEASE_STORAGE';
  final String commodityId;
  final double capacity;
  final String? accountId;
}

class EtfCreateCommand extends Command {
  const EtfCreateCommand({
    required this.etfId,
    required this.units,
    this.accountId,
  });

  @override
  String get type => 'ETF_CREATE';
  final String etfId;
  final double units;
  final String? accountId;
}

class EtfRedeemCommand extends Command {
  const EtfRedeemCommand({
    required this.etfId,
    required this.units,
    this.accountId,
  });

  @override
  String get type => 'ETF_REDEEM';
  final String etfId;
  final double units;
  final String? accountId;
}

class IncorporateCommand extends Command {
  const IncorporateCommand({
    required this.name,
    required this.ticker,
    required this.jurisdiction,
    required this.initialCapital,
    this.kind,
    this.shares,
    this.accountId,
  });

  @override
  String get type => 'INCORPORATE';
  final String name;
  final String ticker;
  final String jurisdiction;

  /// 'SHELL' | 'HOLDING' (default 'SHELL').
  final String? kind;
  final double initialCapital;
  final double? shares;
  final String? accountId;
}

class SetDividendCommand extends Command {
  const SetDividendCommand({
    required this.companyId,
    required this.dps,
    this.special,
  });

  @override
  String get type => 'SET_DIVIDEND';
  final String companyId;
  final double dps;
  final bool? special;
}

class IssueDebtCommand extends Command {
  const IssueDebtCommand({
    required this.companyId,
    required this.amount,
    required this.form,
    required this.years,
    this.lenderAccountId,
    this.spread,
    this.couponRate,
    this.kind,
  });

  @override
  String get type => 'ISSUE_DEBT';
  final String companyId;
  final double amount;

  /// 'LOAN' | 'BOND'.
  final String form;
  final double years;
  final String? lenderAccountId;
  final double? spread;
  final double? couponRate;

  /// 'COMMERCIAL' | 'LBO'.
  final String? kind;
}

class TenderOfferCommand extends Command {
  const TenderOfferCommand({
    required this.targetCompanyId,
    required this.price,
    required this.maxShares,
    this.accountId,
  });

  @override
  String get type => 'TENDER_OFFER';
  final String targetCompanyId;
  final double price;
  final double maxShares;
  final String? accountId;
}

class StripAssetsCommand extends Command {
  const StripAssetsCommand({required this.companyId, required this.fraction});

  @override
  String get type => 'STRIP_ASSETS';
  final String companyId;
  final double fraction;
}

class LeveragedMergerCommand extends Command {
  const LeveragedMergerCommand({
    required this.shellCompanyId,
    required this.targetCompanyId,
  });

  @override
  String get type => 'LEVERAGED_MERGER';
  final String shellCompanyId;
  final String targetCompanyId;
}

class TransferCashCommand extends Command {
  const TransferCashCommand({
    required this.fromAccountId,
    required this.toAccountId,
    required this.amount,
  });

  @override
  String get type => 'TRANSFER_CASH';
  final String fromAccountId;
  final String toAccountId;
  final double amount;
}

/// TS `CommandResult`: `{ ok: true, value }` | `{ ok: false, error, code }`.
sealed class CommandResult {
  const CommandResult();

  bool get ok;
}

class CommandOk extends CommandResult {
  const CommandOk(this.value);

  @override
  bool get ok => true;
  final Object? value;
}

class CommandErr extends CommandResult {
  const CommandErr(this.error, this.code);

  @override
  bool get ok => false;
  final String error;
  final String code;
}
