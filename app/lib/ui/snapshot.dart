/// Read-only view of the world for the widgets (port of
/// packages/gui/src/snapshot.ts).
library;

import 'dart:math' as math;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/order_report.dart';

class InstrumentRow {
  const InstrumentRow({
    required this.id,
    required this.symbol,
    required this.name,
    required this.kind,
    required this.price,
    required this.change,
    required this.held,
    this.maxBuy = 0,
    this.maxSell = 0,
    this.askQty = double.infinity,
    this.bidQty = double.infinity,
    this.settledAt,
    this.carry,
  });
  final String id;
  final String symbol;
  final String name;
  final String kind;
  final double price;
  final double change;
  final double held;

  /// Most units the risk check lets the player buy / sell right now.
  final double maxBuy;
  final double maxSell;

  /// Units on offer in the book (what a market buy can take) and bid for
  /// (what a market sell can hit).
  final double askQty;
  final double bidQty;

  /// An expired future's final settlement price (null while it trades).
  final double? settledAt;

  /// For a currency: what shorting it costs and what holding it earns.
  final String? carry;
}

class PlayerRow {
  const PlayerRow({
    required this.cash,
    required this.equity,
    required this.totalAssets,
    required this.totalDebt,
    required this.marginRatio,
    required this.status,
  });
  final double cash;
  final double equity;
  final double totalAssets;
  final double totalDebt;
  final double marginRatio;
  final String status;
}

class PositionRow {
  const PositionRow({
    required this.id,
    required this.symbol,
    required this.qty,
    required this.avgCost,
    required this.price,
    required this.pnl,
  });
  final String id;
  final String symbol;
  final double qty;
  final double avgCost;
  final double price;
  final double pnl;
}

class EventRow {
  const EventRow({
    required this.seq,
    required this.date,
    required this.severity,
    required this.type,
    required this.headline,
  });
  final int seq;
  final String date;
  final String severity;
  final String type;
  final String headline;
}

class CompanyRow {
  const CompanyRow({
    required this.id,
    required this.name,
    required this.ticker,
    required this.kind,
    required this.status,
    required this.price,
    required this.controlled,
    required this.stake,
    required this.cash,
    required this.dps,
    required this.shares,
  });
  final String id;
  final String name;
  final String ticker;
  final String kind;
  final String status;
  final double price;
  final bool controlled;
  final double stake;
  final double cash;
  final double dps;
  final double shares;
}

class OptionRow {
  const OptionRow({
    required this.id,
    required this.underlyingId,
    required this.type,
    required this.strike,
    required this.expiryTick,
    required this.bid,
    required this.ask,
    required this.iv,
    required this.delta,
    required this.held,
  });
  final String id;
  final String underlyingId;
  final String type;
  final double strike;
  final int expiryTick;
  final double bid;
  final double ask;
  final double iv;
  final double delta;
  final double held;
}

class ObjectiveRow {
  const ObjectiveRow(this.id, this.description, {required this.reached});
  final String id;
  final String description;
  final bool reached;
}

class LoanRow {
  const LoanRow(this.id, this.principal, this.rate);
  final String id;
  final double principal;
  final double rate;
}

/// A bank the player can borrow from, or an underlying with options.
class NamedRef {
  const NamedRef(this.id, this.name, [this.price = 0]);
  final String id;
  final String name;
  final double price;
}

class Snapshot {
  const Snapshot({
    required this.scenarioName,
    required this.tick,
    required this.date,
    required this.maxTicks,
    required this.instruments,
    required this.selected,
    required this.depth,
    required this.candles,
    required this.player,
    required this.positions,
    required this.events,
    required this.economies,
    required this.companies,
    required this.objectives,
    required this.counters,
    required this.options,
    required this.loans,
    required this.lenders,
    required this.optionables,
  });
  final String scenarioName;
  final int tick;
  final String date;
  final int maxTicks;
  final List<InstrumentRow> instruments;
  final String? selected;
  final L2Depth? depth;
  final List<Candle> candles;
  final PlayerRow player;
  final List<PositionRow> positions;
  final List<EventRow> events;
  final List<Economy> economies;
  final List<CompanyRow> companies;
  final List<ObjectiveRow> objectives;
  final Map<String, num> counters;
  final List<OptionRow> options;
  final List<LoanRow> loans;
  final List<NamedRef> lenders;
  final List<NamedRef> optionables;

  bool get done => tick >= maxTicks;
  InstrumentRow? get selectedRow {
    for (final i in instruments) {
      if (i.id == selected) return i;
    }
    return null;
  }
}

String playerAccountId(WorldState w) => w.entities[w.playerEntityId]!.accountId;

Snapshot makeSnapshot(WorldState w, String? selected) {
  final acct = w.accounts[playerAccountId(w)]!;
  final bs = balanceSheet(w, acct);
  final instruments = [
    for (final i in w.instruments.values)
      if (i.listed && !i.delisted) _row(w, acct, i),
    // Expired futures stay in view (settled price), not vanish.
    for (final i in w.instruments.values)
      if (i is FutureInstrument && i.settled) _expired(i),
  ];
  final sel = selected != null && w.instruments.containsKey(selected)
      ? selected
      : instruments.firstOrNull?.id;
  final book = sel == null ? null : w.books[sel];
  final def = getScenario(w.scenarioId);
  final reached = def == null ? <String, bool>{} : crisisReached(w, def);
  final candles = sel == null ? <Candle>[] : (w.candles[sel] ?? <Candle>[]);
  return Snapshot(
    scenarioName: w.scenarioName,
    tick: w.tick,
    date: formatDate(w.tick, w.startYear),
    maxTicks: w.durationTicks,
    instruments: instruments,
    selected: sel,
    depth: book == null ? null : l2Depth(book),
    candles: candles.sublist(candles.length > 240 ? candles.length - 240 : 0),
    player: PlayerRow(
      cash: acct.cash,
      equity: bs.equity,
      totalAssets: bs.totalAssets,
      totalDebt: bs.totalDebt,
      marginRatio: bs.marginRatio,
      status: acct.status,
    ),
    positions: [
      for (final MapEntry(key: id, value: p) in acct.positions.entries)
        if (p.qty.abs() > 1e-9) _position(w, id, p),
    ],
    events: [
      for (final e in w.events.reversed.take(60))
        EventRow(
          seq: e.seq,
          date: formatDate(e.tick, w.startYear),
          severity: e.severity,
          type: e.type,
          headline: e.headline,
        ),
    ],
    economies: w.economies.values.toList(),
    companies: [for (final c in w.companies.values) _company(w, c)],
    objectives: [
      for (final o in def?.objectives ?? <ScenarioObjective>[])
        ObjectiveRow(o.id, o.description, reached: reached[o.id] ?? false),
    ],
    counters: w.counters.toJson().cast<String, num>(),
    options: [
      for (final o in w.options.values)
        if (!o.expired) _option(w, acct, o),
    ],
    loans: [
      for (final l in w.loans.values)
        if (l.borrowerAccountId == acct.id && l.status == 'ACTIVE')
          LoanRow(
            l.id,
            l.principal,
            l.rateType == 'FIXED'
                ? l.fixedRate
                : (w.economies[l.economyId]?.baseRate ?? 0) + l.spread,
          ),
    ],
    lenders: [
      for (final c in w.companies.values)
        if (c.kind == 'BANK' && c.status == 'ACTIVE')
          NamedRef(c.accountId, c.name),
    ],
    optionables: [
      for (final id in {
        for (final a in w.agents)
          if (a is OptionsDeltaHedgerState) ...a.underlyingIds,
      })
        NamedRef(
          id,
          w.instruments[id]?.symbol ?? id,
          w.instruments.containsKey(id) ? markPrice(w, id) : 0,
        ),
    ],
  );
}

InstrumentRow _row(WorldState w, Account acct, Instrument i) {
  final price = markPrice(w, i.id);
  final c = w.candles[i.id];
  final first = c != null && c.isNotEmpty
      ? c[c.length - 8 < 0 ? 0 : c.length - 8].open
      : price;
  return InstrumentRow(
    id: i.id,
    symbol: i.symbol,
    name: i.name,
    kind: i.kind,
    price: price,
    change: first != 0 ? price / first - 1 : 0,
    held: acct.positions[i.id]?.qty ?? 0,
    maxBuy: maxOrderQty(w, acct, i.id, 'BUY'),
    maxSell: maxOrderQty(w, acct, i.id, 'SELL'),
    askQty: _liquidity(w, i.id, 'SELL'),
    bidQty: _liquidity(w, i.id, 'BUY'),
    carry: i is FxSpotInstrument ? _carry(w, acct, i) : null,
  );
}

/// The carry trade in one line: a short pays the currency's base rate plus
/// the borrow spreads; the proceeds (home cash) earn the home rate.
String _carry(WorldState w, Account acct, FxSpotInstrument i) {
  final base = riskFreeRate(w, i.baseEconomyId);
  final home = numeraireEconomy(w).baseRate;
  final dep = w.config.depositSpread;
  final borrow = base + i.borrowSpread + acct.margin.borrowSpread;
  return 'Shorting ${i.baseCurrency} borrows it at ${pct(borrow)} a year and '
      'the proceeds earn ${pct(math.max(0, home - dep))}; holding it earns '
      '${pct(math.max(0, base - dep))}.';
}

/// Visible units resting on [side] of [id]'s book (0 without a book).
double _liquidity(WorldState w, String id, String side) {
  final b = w.books[id];
  return b == null ? 0 : sideLiquidity(b, side).floorToDouble();
}

InstrumentRow _expired(FutureInstrument i) => InstrumentRow(
  id: i.id,
  symbol: i.symbol,
  name: i.name,
  kind: i.kind,
  price: i.finalSettlementPrice ?? 0,
  change: 0,
  held: 0,
  settledAt: i.finalSettlementPrice ?? 0,
);

PositionRow _position(WorldState w, String id, Position p) {
  final inst = w.instruments[id];
  final price = inst != null ? markPrice(w, id) : 0.0;
  final mult = inst?.multiplier ?? 1;
  return PositionRow(
    id: id,
    symbol: inst?.symbol ?? id,
    qty: p.qty,
    avgCost: p.avgCost,
    price: price,
    pnl: (price - p.avgCost) * p.qty * mult,
  );
}

CompanyRow _company(WorldState w, Company c) => CompanyRow(
  id: c.id,
  name: c.name,
  ticker: c.ticker,
  kind: c.kind,
  status: c.status,
  price: w.instruments.containsKey(c.equityId) ? markPrice(w, c.equityId) : 0,
  controlled: controls(w, w.playerEntityId, c.id),
  stake: stakeFraction(w, w.playerEntityId, c.id),
  cash: w.accounts[c.accountId]?.cash ?? 0,
  dps: c.dividendPerShare,
  shares: c.sharesOutstanding,
);

OptionRow _option(WorldState w, Account acct, OptionSeries o) {
  final q = quoteOption(w, o);
  return OptionRow(
    id: o.id,
    underlyingId: o.underlyingId,
    type: o.type,
    strike: o.strike,
    expiryTick: o.expiryTick,
    bid: q.bid,
    ask: q.ask,
    iv: q.iv,
    delta: q.greeks.delta,
    held: acct.options[o.id]?.qty ?? 0,
  );
}
