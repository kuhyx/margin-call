/// Exchange (part 2): order request/result types, hooks, settlement and
/// average-cost position accounting.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/market/tape.dart';

const double _eps = 1e-9;

/// TS `OrderRequest` union.
sealed class OrderRequest {
  OrderRequest({required this.accountId, required this.instrumentId});

  String get type;
  String accountId;
  String instrumentId;
}

class LimitOrderRequest extends OrderRequest {
  LimitOrderRequest({
    required super.accountId,
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.price,
    this.tag,
    this.postOnly,
  });

  @override
  String get type => 'LIMIT';
  String side;
  double qty;
  double price;
  String? tag;
  bool? postOnly;
}

class MarketOrderRequest extends OrderRequest {
  MarketOrderRequest({
    required super.accountId,
    required super.instrumentId,
    required this.side,
    required this.qty,
    this.tag,
  });

  @override
  String get type => 'MARKET';
  String side;
  double qty;
  String? tag;
}

class StopLossOrderRequest extends OrderRequest {
  StopLossOrderRequest({
    required super.accountId,
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.stopPrice,
    this.limitPrice,
    this.tag,
  });

  @override
  String get type => 'STOP_LOSS';
  String side;
  double qty;
  double stopPrice;
  double? limitPrice;
  String? tag;
}

class IcebergOrderRequest extends OrderRequest {
  IcebergOrderRequest({
    required super.accountId,
    required super.instrumentId,
    required this.side,
    required this.qty,
    required this.price,
    required this.displaySize,
    this.tag,
  });

  @override
  String get type => 'ICEBERG';
  String side;
  double qty;
  double price;
  double displaySize;
  String? tag;
}

class CancelOrderRequest extends OrderRequest {
  CancelOrderRequest({
    required super.accountId,
    required super.instrumentId,
    required this.orderId,
  });

  @override
  String get type => 'CANCEL';
  String orderId;
}

/// `status` is an OrderStatus: 'FILLED' | 'PARTIAL' | 'RESTING' |
/// 'CANCELLED' | 'REJECTED' | 'STOP_PENDING'.
class OrderResult {
  OrderResult({
    required this.orderId,
    required this.status,
    required this.filledQty,
    required this.avgPrice,
    required this.remainingQty,
    required this.fills,
    this.reason,
  });

  String orderId;
  String status;
  double filledQty;
  double? avgPrice;
  double remainingQty;
  String? reason;
  List<Fill> fills;
}

/// Optional per-tick listeners (wired by the engine; not persisted).
class ExchangeHooks {
  ExchangeHooks({this.onFill, this.canFill});

  void Function(WorldState w, Fill fill)? onFill;
  double Function(WorldState w, RestingOrder resting, double qty, double price)?
  canFill;
}

/// TS module-level `let hooks`.
ExchangeHooks exchangeHooks = ExchangeHooks();

void setExchangeHooks({
  void Function(WorldState w, Fill fill)? onFill,
  double Function(WorldState w, RestingOrder resting, double qty, double price)?
  canFill,
}) {
  exchangeHooks = ExchangeHooks(onFill: onFill, canFill: canFill);
}

/// Move cash & units, maintain avg cost / realized P&L / short interest,
/// record market data.
void settleFill(WorldState w, Instrument inst, Fill f) {
  final buyer = getAccount(w, f.buyAccountId);
  final seller = getAccount(w, f.sellAccountId);
  final cash = f.price * f.qty * inst.multiplier;
  buyer.cash -= cash;
  seller.cash += cash;
  final siBefore = _shortOf(buyer, inst.id) + _shortOf(seller, inst.id);
  applyPositionChange(w, buyer, inst, f.qty, f.price);
  applyPositionChange(w, seller, inst, -f.qty, f.price);
  final siAfter = _shortOf(buyer, inst.id) + _shortOf(seller, inst.id);
  inst.shortInterest = math.max(0, inst.shortInterest + siAfter - siBefore);

  final book = w.books[inst.id];
  if (book != null) {
    book
      ..lastPrice = f.price
      ..lastTradeTick = w.tick
      ..dayOpen ??= f.price
      ..dayHigh = math.max(book.dayHigh ?? f.price, f.price)
      ..dayLow = math.min(book.dayLow ?? f.price, f.price)
      ..dayVolume += f.qty
      ..totalVolume += f.qty;
  }
  if (f.price < 0) w.counters.negativePriceTrades += 1;
  recordCandle(w, inst.id, f.price, f.qty);
  w.recentFills.add(f);
  if (w.recentFills.length > w.config.maxRecentFills) {
    w.recentFills.removeRange(
      0,
      w.recentFills.length - w.config.maxRecentFills,
    );
  }
  exchangeHooks.onFill?.call(w, f);
}

double _shortOf(Account a, String iid) =>
    math.max(0, -(a.positions[iid]?.qty ?? 0.0));

/// Signed position update with average-cost accounting. Returns realized P&L.
double applyPositionChange(
  WorldState w,
  Account acct,
  Instrument inst,
  double dq,
  double price,
) {
  final p = acct.positions[inst.id] ??= Position(
    qty: 0,
    avgCost: price,
    realizedPnl: 0,
  );
  double realized = 0;
  if (p.qty == 0 || p.qty.sign == dq.sign) {
    final newQty = p.qty + dq;
    p.avgCost = (p.avgCost * p.qty.abs() + price * dq.abs()) / newQty.abs();
    p.qty = newQty;
  } else {
    final closing = math.min(dq.abs(), p.qty.abs());
    realized = closing * (price - p.avgCost) * p.qty.sign * inst.multiplier;
    p.qty += dq;
    if (p.qty.abs() < _eps) p.qty = 0;
    if (dq.abs() > closing + _eps) p.avgCost = price; // flipped through zero
  }
  p.realizedPnl += realized;
  acct.stats.realizedGainsYtd += realized;
  _recordRealizedForCompany(w, acct, inst, realized);
  if (p.qty == 0 && p.realizedPnl.abs() < _eps) acct.positions.remove(inst.id);
  return realized;
}

void _recordRealizedForCompany(
  WorldState w,
  Account acct,
  Instrument inst,
  double realized,
) {
  if (realized == 0) return;
  final ent = w.entities[acct.ownerId];
  final companyId = ent?.companyId;
  final company = companyId != null && companyId.isNotEmpty
      ? w.companies[companyId]
      : null;
  if (company == null) return;
  // Participation exemption: gains on >=10% equity stakes are exempt in a
  // HOLDING_HAVEN.
  if (inst is EquityInstrument && company.jurisdiction == 'HOLDING_HAVEN') {
    final held = (acct.positions[inst.id]?.qty ?? 0.0).abs();
    if ((held + 0) / math.max(1.0, inst.sharesOutstanding) >= 0.1 ||
        realized > 0) {
      company.accruals.exemptGains += realized;
      return;
    }
  }
  company.accruals.realizedGains += realized;
}

/// Off-book transfer at an agreed price (tender offers, ETF creation,
/// deliveries).
void transferUnits(
  WorldState w,
  String instrumentId,
  String fromId,
  String toId,
  double qty,
  double price,
) {
  if (qty <= 0) return;
  final inst = getInstrument(w, instrumentId);
  final from = getAccount(w, fromId);
  final to = getAccount(w, toId);
  final cash = price * qty * inst.multiplier;
  to.cash -= cash;
  from.cash += cash;
  final siBefore = _shortOf(from, instrumentId) + _shortOf(to, instrumentId);
  applyPositionChange(w, to, inst, qty, price);
  applyPositionChange(w, from, inst, -qty, price);
  inst.shortInterest = math.max(
    0,
    inst.shortInterest +
        _shortOf(from, instrumentId) +
        _shortOf(to, instrumentId) -
        siBefore,
  );
}
