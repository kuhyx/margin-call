/// Level-2 order book ladder (port of DepthLadder.tsx). Tap a level to use
/// its price in the order ticket.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/market/orderbook.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class DepthLadder extends StatelessWidget {
  const DepthLadder({
    required this.depth,
    required this.onPrice,
    this.levels = 10,
    super.key,
  });
  final L2Depth? depth;
  final ValueChanged<double> onPrice;

  /// Price levels shown per side.
  final int levels;

  @override
  Widget build(BuildContext context) {
    final d = depth;
    if (d == null) return const Hint('Empty');
    final max = [
      1.0,
      ...d.asks.map((l) => l.qty),
      ...d.bids.map((l) => l.qty),
    ].reduce(math.max);
    final scheme = Theme.of(context).colorScheme;
    final success = Theme.of(context).extension<AppStatusColors>()!.success;
    Widget level(DepthLevel l, {required bool bid}) => AppTip(
      word: 'Trade',
      demo: AppDemo.select,
      child: AppTap(
        key: ValueKey('${bid ? 'bid' : 'ask'}-${l.price}'),
        onTap: () => onPrice(l.price),
        child: Stack(
          children: [
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: bid ? Alignment.centerLeft : Alignment.centerRight,
                widthFactor: l.qty / max,
                child: ColoredBox(
                  color: (bid ? success : scheme.error).withValues(alpha: 0.18),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
              child: Row(
                children: [
                  Expanded(child: Text(bid ? qty(l.qty) : '')),
                  Expanded(
                    child: Text(
                      px(l.price),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: bid ? success : scheme.error),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      bid ? '' : qty(l.qty),
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final spread = d.spread;
    final last = d.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Expanded(child: Text('Bid')),
            Expanded(child: Text('Price', textAlign: TextAlign.center)),
            Expanded(child: Text('Ask', textAlign: TextAlign.end)),
          ],
        ),
        for (final l in d.asks.take(levels).toList().reversed)
          level(l, bid: false),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Text(
            '↔ ${spread != null ? px(spread) : '—'}'
            ' · Last ${last != null ? px(last) : '—'}',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
        for (final l in d.bids.take(levels)) level(l, bid: true),
      ],
    );
  }
}
