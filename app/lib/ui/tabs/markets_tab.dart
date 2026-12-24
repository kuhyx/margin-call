/// Market watch + the selected instrument's chart, L2 book and order ticket
/// (port of MarketWatch.tsx + InstrumentPanel.tsx, stacked for a phone).
library;

import 'package:design_system/design_system.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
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
  String _view = 'trade';

  Widget _chips(Snapshot s) => SizedBox(
    height: 48,
    child: Row(
      children: [
        for (final i in s.instruments)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: ChoiceChip(
                key: ValueKey('watch-${i.id}'),
                showCheckmark: false,
                selected: i.id == s.selected,
                onSelected: (_) {
                  _picked = null;
                  widget.onSelect(i.id);
                },
                label: FittedBox(
                  child: Text(
                    i.settledAt != null
                        ? '${i.symbol} expired'
                        : '${i.symbol} ${px(i.price)}',
                    // The picked chip is gold: its ink label must stay.
                    style: TextStyle(
                      color: i.id == s.selected
                          ? null
                          : signColor(context, i.change),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _header(InstrumentRow inst) {
    final t = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            '${inst.symbol} · ${inst.name}',
            overflow: TextOverflow.ellipsis,
            style: t.titleMedium,
          ),
        ),
        Text(px(inst.price), style: t.titleLarge),
        const SizedBox(width: AppSpacing.xs),
        Text(
          pct(inst.change),
          style: TextStyle(color: signColor(context, inst.change)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final inst = s.selectedRow;
    final Widget main;
    if (inst == null) {
      main = const Hint('No listed instruments.');
    } else if (inst.settledAt != null) {
      main = Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${inst.symbol} · ${inst.name}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Hint(
              'Expired. Settled at ${px(inst.settledAt!)}; it no longer '
              'trades. Trade the next contract instead.',
            ),
            Expanded(child: PriceChart(candles: s.candles, height: null)),
          ],
        ),
      );
    } else {
      main = Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(inst),
            Hint(
              '${pct(inst.change)} today · ${inst.kind}'
              '${inst.held != 0 ? ' · you hold ${qty(inst.held)}' : ''}',
            ),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'trade', label: Text('Trade')),
                ButtonSegment(value: 'book', label: Text('Order book')),
              ],
              selected: {_view},
              onSelectionChanged: (v) => setState(() => _view = v.first),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (_view == 'trade') ...[
              Expanded(child: PriceChart(candles: s.candles, height: null)),
              const SizedBox(height: AppSpacing.sm),
              const Text('Order ticket'),
              OrderTicket(
                key: ValueKey('ticket-${inst.id}'),
                inst: inst,
                run: widget.run,
                pickedPrice: _picked,
              ),
            ] else ...[
              const Hint('Tap a level to trade at its price.'),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: c.maxWidth,
                      child: DepthLadder(
                        depth: s.depth,
                        levels: 6,
                        onPrice: (p) => setState(() {
                          _picked = p;
                          _view = 'trade';
                        }),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }
    return MinFit(
      minHeight: 520,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_chips(s), main],
        ),
      ),
    );
  }
}
