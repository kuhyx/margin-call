/// Order entry for the selected instrument (port of OrderTicket.tsx).
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

const orderTypes = <(String, String, String)>[
  (
    'MARKET',
    'Market',
    'Fill now against resting orders; any unfilled rest is cancelled.',
  ),
  ('LIMIT', 'Limit', 'Rest in the book at your price or better.'),
  (
    'STOP_LOSS',
    'Stop',
    'Becomes a market order once the last trade crosses the stop.',
  ),
  ('ICEBERG', 'Iceberg', 'A limit order that only shows part of its size.'),
];

class OrderTicket extends StatefulWidget {
  const OrderTicket({
    required this.inst,
    required this.run,
    this.pickedPrice,
    super.key,
  });
  final InstrumentRow inst;
  final RunCommand run;

  /// A price tapped in the depth ladder (switches Market to Limit).
  final double? pickedPrice;

  @override
  State<OrderTicket> createState() => _OrderTicketState();
}

class _OrderTicketState extends State<OrderTicket> {
  String _type = 'MARKET';
  final _qty = TextEditingController(text: '100');
  late final _price = TextEditingController(text: px(widget.inst.price));
  final _show = TextEditingController(text: '20');

  @override
  void initState() {
    super.initState();
    final p = widget.pickedPrice;
    if (p != null) {
      _price.text = jsStr(p);
      _type = 'LIMIT';
    }
  }

  @override
  void didUpdateWidget(OrderTicket old) {
    super.didUpdateWidget(old);
    if (old.inst.id != widget.inst.id) _price.text = px(widget.inst.price);
    final p = widget.pickedPrice;
    if (p != null && p != old.pickedPrice) {
      _price.text = jsStr(p);
      if (_type == 'MARKET') _type = 'LIMIT';
    }
  }

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    _show.dispose();
    super.dispose();
  }

  bool get _valid {
    final q = parseNum(_qty.text) ?? 0;
    final p = parseNum(_price.text);
    final s = parseNum(_show.text) ?? 0;
    return q > 0 &&
        (_type == 'MARKET' || p != null) &&
        (_type != 'ICEBERG' || s > 0);
  }

  /// Most units [side] can trade now: the risk check at the best price
  /// and, for a market order, what the book holds on the other side.
  double _max(String side) {
    final i = widget.inst;
    final risk = side == 'BUY' ? i.maxBuy : i.maxSell;
    if (_type != 'MARKET') return risk;
    return math.min(risk, side == 'BUY' ? i.askQty : i.bidQty);
  }

  /// Nobody on the other side of the book for a market order.
  bool _empty(String side) =>
      _type == 'MARKET' &&
      (side == 'BUY' ? widget.inst.askQty : widget.inst.bidQty) <= 0;

  bool _over(String side) => (parseNum(_qty.text) ?? 0) > _max(side);

  String? _note;

  /// Over the limit: trade the most it can be (and say so).
  void _press(String side) {
    if (!_over(side)) return _submit(side);
    final m = _max(side);
    final verb = side == 'BUY' ? 'buy' : 'sell';
    if (_empty(side)) {
      final who = side == 'BUY' ? 'selling' : 'bidding for';
      setState(
        () => _note =
            'Nobody is $who ${widget.inst.symbol} right now. Use a Limit '
            'order to wait in the book, or advance the clock.',
      );
      return;
    }
    if (m <= 0) {
      setState(() => _note = 'You cannot $verb any now.');
      return;
    }
    _qty.text = jsStr(m);
    _submit(side);
    setState(() => _note = 'You can $verb at most ${qty(m)}; sent ${qty(m)}.');
  }

  void _submit(String side) {
    _note = null;
    final id = widget.inst.id;
    final q = parseNum(_qty.text)!;
    final p = parseNum(_price.text) ?? 0;
    final order = switch (_type) {
      'MARKET' => MarketOrderLoose(instrumentId: id, side: side, qty: q),
      'LIMIT' => LimitOrderLoose(
        instrumentId: id,
        side: side,
        qty: q,
        price: p,
      ),
      'STOP_LOSS' => StopLossOrderLoose(
        instrumentId: id,
        side: side,
        qty: q,
        stopPrice: p,
      ),
      _ => IcebergOrderLoose(
        instrumentId: id,
        side: side,
        qty: q,
        price: p,
        displaySize: parseNum(_show.text)!,
      ),
    };
    widget.run(
      OrderCommand(order),
      '$side ${jsStr(q)} ${widget.inst.symbol} $_type',
    );
  }

  @override
  Widget build(BuildContext context) {
    final valid = _valid;
    final help = orderTypes.firstWhere((t) => t.$1 == _type).$3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final (id, label, _) in orderTypes)
              ButtonSegment(value: id, label: Text(label)),
          ],
          selected: {_type},
          onSelectionChanged: (s) => setState(() => _type = s.first),
        ),
        Hint(help),
        Gap(
          children: [
            SizedBox(
              width: 120,
              child: NumField(
                controller: _qty,
                label: 'Quantity',
                onChanged: (_) => setState(() => _note = null),
              ),
            ),
            TextButton(
              key: const ValueKey('max-buy'),
              onPressed: _max('BUY') > 0
                  ? () => setState(() {
                      _note = null;
                      _qty.text = jsStr(_max('BUY'));
                    })
                  : null,
              child: Text('Max ${qty(_max('BUY'))}'),
            ),
            if (_type != 'MARKET')
              SizedBox(
                width: 120,
                child: NumField(
                  controller: _price,
                  label: _type == 'STOP_LOSS' ? 'Stop price' : 'Limit price',
                  onChanged: (_) => setState(() {}),
                ),
              ),
            if (_type == 'ICEBERG')
              SizedBox(
                width: 120,
                child: NumField(
                  controller: _show,
                  label: 'Visible size',
                  onChanged: (_) => setState(() {}),
                ),
              ),
          ],
        ),
        if (widget.inst.carry case final c?) Hint(c),
        if (_note != null) Hint(_note!),
        Row(
          children: [
            Expanded(
              child: _Greyed(
                when: _over('BUY'),
                child: FilledButton(
                  onPressed: valid ? () => _press('BUY') : null,
                  child: const Text('Buy'),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _Greyed(
                when: _over('SELL'),
                child: OutlinedButton(
                  onPressed: valid ? () => _press('SELL') : null,
                  child: const Text('Sell / Short'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Looks disabled but stays tappable: a tap explains the limit.
class _Greyed extends StatelessWidget {
  const _Greyed({required this.when, required this.child});
  final bool when;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      // one-look: the shared button, faded; it must still take the tap
      Opacity(opacity: when ? 0.5 : 1, child: child);
}
