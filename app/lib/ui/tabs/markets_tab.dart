/// Market watch + the selected instrument's chart, L2 book and order ticket
/// (port of MarketWatch.tsx + InstrumentPanel.tsx, stacked for a phone).
library;

import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:margin_call/ui/widgets/depth_ladder.dart';
import 'package:margin_call/ui/widgets/order_ticket.dart';
import 'package:margin_call/ui/widgets/price_chart.dart';
import 'package:material_ui/material_ui.dart';

class MarketsTab extends StatefulWidget {
  const MarketsTab({
    required this.s,
    required this.run,
    required this.onSelect,
    super.key,
  });
  final Snapshot s;
  final RunCommand run;
  final ValueChanged<String> onSelect;

  @override
  State<MarketsTab> createState() => _MarketsTabState();
}

class _MarketsTabState extends State<MarketsTab> {
  double? _picked;

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final inst = s.selectedRow;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final i in s.instruments)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    key: ValueKey('watch-${i.id}'),
                    selected: i.id == s.selected,
                    onSelected: (_) {
                      _picked = null;
                      widget.onSelect(i.id);
                    },
                    label: Text(
                      i.settledAt != null
                          ? '${i.symbol} expired'
                          : '${i.symbol} ${px(i.price)}',
                      style: TextStyle(color: signColor(context, i.change)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (inst == null)
          const Hint('No listed instruments.')
        else if (inst.settledAt != null)
          Panel(
            children: [
              Text(
                '${inst.symbol} · ${inst.name}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Hint(
                'Expired. Settled at ${px(inst.settledAt!)}; it no longer '
                'trades. Trade the next contract instead.',
              ),
              PriceChart(candles: s.candles),
            ],
          )
        else ...[
          Panel(
            children: [
              Text(
                '${inst.symbol} · ${inst.name}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    px(inst.price),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    '${pct(inst.change)} today',
                    style: TextStyle(color: signColor(context, inst.change)),
                  ),
                ],
              ),
              Hint(
                '${inst.kind}'
                '${inst.held != 0 ? ' · you hold ${qty(inst.held)}' : ''}',
              ),
              PriceChart(candles: s.candles),
            ],
          ),
          Panel(
            children: [
              const Text('Order ticket'),
              const SizedBox(height: AppSpacing.sm),
              OrderTicket(
                key: ValueKey('ticket-${inst.id}'),
                inst: inst,
                run: widget.run,
                pickedPrice: _picked,
              ),
            ],
          ),
          Panel(
            children: [
              const Text('Order book (L2) · tap a level to use its price'),
              const SizedBox(height: AppSpacing.sm),
              DepthLadder(
                depth: s.depth,
                onPrice: (p) => setState(() => _picked = p),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
