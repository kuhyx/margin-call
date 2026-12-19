/// Maintenance-margin engine, run every tick.
///
///   Margin_Ratio = (Total_Assets − Total_Debt) / Total_Assets
///
/// A breach fires real MARKET orders (tag LIQUIDATION) on the LOB, largest
/// exposures first, sized to restore the initial ratio:
///   (E)/(A − D) = initial  ⇒  D = A − E / initial
/// Liquidation per instrument per tick is capped by visible book depth so that
/// cascades unfold over several ticks (and trigger *other* accounts' calls).
/// Accounts whose equity goes negative are wiped; the deficit is a loss to the
/// lending bank (call-money loan write-off).
library;

import 'dart:math' as math;

import 'package:margin_call/engine/accounts/valuation.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/instruments/options_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';

const double _maxBookShare = 0.5;

void runMarginChecks(WorldState w) {
  for (final acct in w.accounts.values) {
    if (!acct.margin.enabled || acct.unlimited || acct.status == 'BANKRUPT') {
      continue;
    }
    checkAccount(w, acct);
  }
}

void checkAccount(WorldState w, Account acct) {
  final bs = balanceSheet(w, acct);
  if (bs.totalDebt <= 1e-6) {
    if (acct.status == 'LIQUIDATING') acct.status = 'ACTIVE';
    return;
  }
  if (bs.marginRatio >= acct.margin.maintenanceRatio) {
    if (acct.status == 'LIQUIDATING' &&
        bs.marginRatio >=
            math.min(
              acct.margin.initialRatio,
              acct.margin.maintenanceRatio * 1.25,
            )) {
      acct.status = 'ACTIVE';
    }
    return;
  }
  if (acct.status != 'LIQUIDATING') {
    acct.status = 'LIQUIDATING';
    acct.stats.marginCalls += 1;
    w.counters.marginCalls += 1;
    emit(
      w,
      'MARGIN_CALL',
      'MARGIN CALL: ${acct.name} at ${jsFixed(bs.marginRatio * 100, 1)}% '
          '(maintenance ${jsFixed(acct.margin.maintenanceRatio * 100, 0)}%) '
          '— forced liquidation',
      {
        'accountId': acct.id,
        'marginRatio': bs.marginRatio,
        'equity': bs.equity,
      },
      acct.ownerId == w.playerEntityId ? 'critical' : 'warn',
    );
  }
  // Pull this account's resting orders that would add exposure so they cannot
  // re-lever the book; orders that shrink a position (a short's bids) stay.
  for (final b in w.books.values) {
    cancelAddingOrders(b, acct);
  }
  final target = math.max(
    acct.margin.initialRatio,
    acct.margin.maintenanceRatio * 1.5,
  );
  final wipeout = bs.equity <= 0;
  var toReduce = wipeout
      ? double.infinity
      : math.max<double>(0, bs.totalAssets - bs.equity / target);
  _liquidate(w, acct, toReduce, (reduced) {
    toReduce -= reduced;
    return toReduce > 0;
  });
  final after = balanceSheet(w, acct);
  if (after.equity < 0 &&
      after.grossExposure < 1e-6 &&
      after.loansPayable < 1e-6) {
    _writeOff(w, acct, -after.equity);
  }
}

class _Exposure {
  _Exposure(this.id, this.value, this.qty);
  final String id;
  final double value;
  final double qty;
}

void _liquidate(
  WorldState w,
  Account acct,
  double amount,
  bool Function(double notional) onReduced,
) {
  final exposures = <_Exposure>[];
  for (final en in acct.positions.entries) {
    final iid = en.key;
    final p = en.value;
    if (p.qty == 0) continue;
    final inst = w.instruments[iid];
    if (inst == null || !inst.listed || inst.delisted || inst.halted) continue;
    exposures.add(
      _Exposure(
        iid,
        (p.qty * markPrice(w, iid) * inst.multiplier).abs(),
        p.qty,
      ),
    );
  }
  stableSort(exposures, (a, b) {
    final c = cmpNum(b.value, a.value);
    return c != 0 ? c : jsLocaleCompare(a.id, b.id);
  });
  // Long options are sold back to the dealer first (cheapest de-risking).
  // Snapshot: a full close removes the entry from acct.options.
  for (final op in acct.options.values.toList()) {
    if (op.qty > 0) tradeOption(w, acct.id, op.seriesId, 'SELL', op.qty);
  }
  for (final e in exposures) {
    final inst = w.instruments[e.id]!;
    final book = w.books[e.id];
    if (book == null) continue;
    final side = e.qty > 0 ? 'SELL' : 'BUY';
    final px = math.max(1e-9, markPrice(w, e.id).abs() * inst.multiplier);
    final avail = sideLiquidity(book, side == 'SELL' ? 'BUY' : 'SELL');
    final want = e.qty.abs();
    final qty = math.min(
      want,
      math.max(avail * _maxBookShare, math.min<double>(want, 1)),
    );
    if (qty <= 0) continue;
    final res = submitOrder(
      w,
      MarketOrderRequest(
        accountId: acct.id,
        instrumentId: e.id,
        side: side,
        qty: qty,
        tag: 'LIQUIDATION',
      ),
    );
    if (res.filledQty > 0) {
      acct.stats.forcedLiquidationQty += res.filledQty;
      final notional =
          res.filledQty * (res.avgPrice ?? 0).abs() * inst.multiplier;
      acct.stats.forcedLiquidationNotional += notional;
      w.counters.forcedLiquidations += 1;
      w.counters.forcedLiquidationNotional += notional;
      emit(
        w,
        'FORCED_LIQUIDATION',
        '${acct.name} forced to ${side == 'SELL' ? 'sell' : 'buy back'} '
            '${jsFixed(res.filledQty, 0)} ${inst.symbol} @ '
            '${jsFixed(res.avgPrice ?? 0, 2)}',
        {
          'accountId': acct.id,
          'instrumentId': e.id,
          'qty': res.filledQty,
          'side': side,
          'price': res.avgPrice ?? 0,
        },
        'warn',
      );
      if (!onReduced(res.filledQty * px)) return;
    }
  }
}

/// Negative equity after full liquidation: lender eats the loss, account is
/// closed.
void _writeOff(WorldState w, Account acct, double deficit) {
  final lenderId = acct.margin.lenderBankCompanyId;
  final bank = lenderId != null && lenderId.isNotEmpty
      ? w.companies[lenderId]
      : null;
  final bankBook = bank?.bank;
  if (bankBook != null && acct.cash < 0) {
    final loss = math.min(deficit, -acct.cash);
    bankBook.loanLosses += loss;
    bankBook.callLoansFunded = math.max(0, bankBook.callLoansFunded - loss);
    bank!.accruals.otherIncome -= loss;
  } else {
    final sys = w.accounts[w.systemAccountId];
    if (sys != null) sys.cash -= deficit;
  }
  acct
    ..cash += deficit
    ..status = 'BANKRUPT';
  w.counters.bankruptcies += 1;
  emit(
    w,
    'ACCOUNT_BANKRUPT',
    '${acct.name} wiped out — ${jsFixed(deficit, 0)} deficit written off by '
        '${bank?.name ?? 'the clearing house'}',
    {'accountId': acct.id, 'deficit': deficit},
    'critical',
  );
}
