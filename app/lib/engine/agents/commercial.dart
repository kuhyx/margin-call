/// Real-economy agents: CommercialCommodityHedger and CommercialBankAI.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/accounts/valuation.dart';
import 'package:margin_call/engine/core/clock.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';
import 'package:margin_call/engine/corporate/accounting.dart';
import 'package:margin_call/engine/instruments/commodity_math.dart';
import 'package:margin_call/engine/market/exchange.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/engine/market/pricing.dart';

// ───── CommercialCommodityHedger (producer / storage operator / consumer) ─────

void stepCommodityHedger(WorldState w, CommodityHedgerState a) {
  final acct = getAccount(w, a.accountId);
  final c = w.commodities[a.commodityId];
  if (c == null) return;
  final lease = acct.storage[c.id];
  if (lease != null) {
    if (a.role == 'PRODUCER') {
      lease.inventory = math.min(
        lease.capacity,
        lease.inventory + a.flowPerTick,
      );
    }
    if (a.role == 'CONSUMER') {
      lease.inventory = math.max(0, lease.inventory - a.flowPerTick);
    }
  }
  final live = stableSort(
    w.instruments.values
        .whereType<FutureInstrument>()
        .where((i) => i.commodityId == c.id && !i.settled && !i.delisted)
        .toList(),
    (x, y) => cmpNum(x.expiryTick, y.expiryTick),
  );
  final front = live.isNotEmpty ? live[0] : null;
  final next = live.length > 1 ? live[1] : null;
  if (front == null) return;
  for (final f in live) {
    cancelAllForAccount(w.books[f.id]!, acct.id, 'AGENT');
  }
  final storageCost = currentStorageCost(w, c.id);
  if (a.role == 'STORAGE' && next != null) {
    // Cash-and-carry: buy front (take delivery into free tanks) if
    // front < next − carry − margin.
    final ticksCarry = math.max(1, next.expiryTick - front.expiryTick);
    final carry = storageCost * ticksCarry;
    final room = freeStorage(w, acct.id, c.id) / front.contractSize;
    final held = acct.positions[front.id]?.qty ?? 0.0;
    final capacityLeft = room - math.max(0, held);
    final nextPx = markPrice(w, next.id);
    final bidPx = nextPx - carry - a.carryMargin;
    if (capacityLeft > 0.5) {
      submitOrder(
        w,
        LimitOrderRequest(
          accountId: acct.id,
          instrumentId: front.id,
          side: 'BUY',
          qty: math.min(a.clip, capacityLeft),
          price: bidPx,
          tag: 'AGENT',
        ),
      );
      final hedge = acct.positions[next.id]?.qty ?? 0.0;
      if (hedge > -held * a.hedgeRatio - 0.5) {
        submitOrder(
          w,
          LimitOrderRequest(
            accountId: acct.id,
            instrumentId: next.id,
            side: 'SELL',
            qty: math.min(a.clip, held * a.hedgeRatio + hedge + 1),
            price: nextPx,
            tag: 'AGENT',
          ),
        );
      }
    }
  } else if (a.role == 'PRODUCER') {
    // Hedge expected production by selling the next contract.
    final target = next ?? front;
    final held = acct.positions[target.id]?.qty ?? 0.0;
    final want =
        -((lease?.inventory ?? 0) / target.contractSize) * a.hedgeRatio;
    if (held > want + 0.5) {
      submitOrder(
        w,
        LimitOrderRequest(
          accountId: acct.id,
          instrumentId: target.id,
          side: 'SELL',
          qty: math.min(a.clip, held - want),
          price: markPrice(w, target.id),
          tag: 'AGENT',
        ),
      );
    }
  } else if (a.role == 'CONSUMER') {
    final target = next ?? front;
    final held = acct.positions[target.id]?.qty ?? 0.0;
    final want = (a.flowPerTick * 60 * a.hedgeRatio) / target.contractSize;
    if (held < want - 0.5) {
      submitOrder(
        w,
        LimitOrderRequest(
          accountId: acct.id,
          instrumentId: target.id,
          side: 'BUY',
          qty: math.min(a.clip, want - held),
          price: markPrice(w, target.id),
          tag: 'AGENT',
        ),
      );
    }
  }
}

// ───── CommercialBankAI: confidence, runs, call loans, fire sales ─────

void stepBank(WorldState w, CommercialBankAIState a) {
  final c = w.companies[a.companyId];
  if (c == null || c.bank == null || c.status != 'ACTIVE') return;
  final acct = getAccount(w, c.accountId);
  final bank = c.bank!;
  final cap = bankCapitalRatio(w, c);
  if (w.tick % ticksPerDay == 0) {
    final stress = clamp(
      (bank.minCapitalRatio * 1.5 - cap) / (bank.minCapitalRatio * 1.5),
      0,
      1,
    );
    final econ = w.economies[c.economyId];
    final panic = math.max<double>(0, -(econ?.outputGap ?? 0)) * 2;
    bank.confidence = clamp(
      bank.confidence +
          0.05 * (1 - bank.confidence) -
          0.25 * stress -
          0.05 * panic,
      0,
      1,
    );
    if (!bank.runActive && bank.confidence < 0.5) {
      bank.runActive = true;
      w.counters.bankRuns += 1;
      emit(
        w,
        'BANK_RUN',
        'BANK RUN at ${c.name}: depositors queue as capital ratio hits '
            '${jsFixed(cap * 100, 1)}%',
        {'companyId': c.id, 'capitalRatio': cap},
        'critical',
      );
    }
    if (bank.runActive) {
      final outflow = bank.deposits * bank.runSpeed * (1 - bank.confidence);
      final wholesale = bank.wholesaleFunding * 0.15 * (1 - bank.confidence);
      bank
        ..deposits -= outflow
        ..wholesaleFunding -= wholesale;
      acct.cash -= outflow + wholesale;
      w.accounts[w.systemAccountId]!.cash += outflow + wholesale;
    }
  }
  if (!a.loansCalled && bank.confidence < a.callLoansBelowConfidence) {
    a.loansCalled = true;
    var n = 0;
    for (final cl in w.accounts.values) {
      if (cl.margin.lenderBankCompanyId == c.id) {
        cl.margin.maintenanceRatio = math.max(
          cl.margin.maintenanceRatio,
          a.calledMaintenanceRatio,
        );
        cl.margin.initialRatio = math.max(
          cl.margin.initialRatio,
          a.calledMaintenanceRatio * 1.2,
        );
        n++;
      }
    }
    emit(
      w,
      'LOANS_CALLED',
      '${c.name} calls in broker loans: margin requirement raised to '
          '${jsFixed(a.calledMaintenanceRatio * 100, 0)}% for ${jsStr(n)} '
          'accounts',
      {'companyId': c.id},
      'critical',
    );
  }
  // Liquidity: fire-sale securities when cash is negative.
  if (acct.cash < 0) {
    // Snapshot like JS Object.entries: orders below may mutate positions.
    for (final MapEntry(key: iid, value: p)
        in acct.positions.entries.toList()) {
      if (p.qty <= 0 || acct.cash >= 0) continue;
      final book = w.books[iid];
      final inst = w.instruments[iid];
      if (book == null || inst == null || !inst.listed || inst.delisted) {
        continue;
      }
      final qty = math.min(
        math.min(p.qty, a.fireSaleClip),
        sideLiquidity(book, 'BUY') * 0.5,
      );
      if (qty > 0) {
        submitOrder(
          w,
          MarketOrderRequest(
            accountId: acct.id,
            instrumentId: iid,
            side: 'SELL',
            qty: qty,
            tag: 'LIQUIDATION',
          ),
        );
      }
    }
  }
  final bs = balanceSheet(w, acct);
  if (bank.runActive &&
      acct.cash < -0.02 * bank.initialDeposits &&
      bs.longValue < 1) {
    declareBankruptcy(w, c, 'bank run');
  }
}
