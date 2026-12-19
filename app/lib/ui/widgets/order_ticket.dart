/// Order entry for the selected instrument (port of OrderTicket.tsx).
library;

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

  void _submit(String side) {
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
                onChanged: (_) => setState(() {}),
              ),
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
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: valid ? () => _submit('BUY') : null,
                child: const Text('Buy'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: valid ? () => _submit('SELL') : null,
                child: const Text('Sell / Short'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
