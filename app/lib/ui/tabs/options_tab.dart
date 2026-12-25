/// Options chain and new series (port of OptionsChain.tsx).
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class OptionsTab extends StatefulWidget {
  const OptionsTab({required this.s, required this.run, super.key});
  final Snapshot s;
  final RunCommand run;

  @override
  State<OptionsTab> createState() => _OptionsTabState();
}

class _OptionsTabState extends State<OptionsTab> {
  final _contracts = TextEditingController(text: '10');
  final _money = TextEditingController(text: '1.1');
  final _days = TextEditingController(text: '5');
  String? _und;
  String _type = 'CALL';

  @override
  void dispose() {
    _contracts.dispose();
    _money.dispose();
    _days.dispose();
    super.dispose();
  }

  void _trade(
    String underlyingId,
    String type,
    double strike,
    int expiryTick,
    String side,
    String symbol,
  ) {
    final n = parseNum(_contracts.text)!;
    widget.run(
      TradeOptionCommand(
        underlyingId: underlyingId,
        optionType: type,
        strike: strike,
        expiryTick: expiryTick,
        side: side,
        contracts: n,
      ),
      '$side ${jsStr(n)} $symbol $type ${jsStr(strike)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    if (s.optionables.isEmpty) {
      return const Center(child: Hint('No options dealer in this scenario.'));
    }
    final ok = (parseNum(_contracts.text) ?? 0) > 0;
    final u =
        s.optionables.where((o) => o.id == _und).firstOrNull ??
        s.optionables.first;
    final strike = math
        .max(1, jsRound(u.price * (parseNum(_money.text) ?? 1)))
        .toDouble();
    final expiry =
        s.tick + math.max(1, jsRound(parseNum(_days.text) ?? 1)).toInt() * 8;
    final rows = stableSort([...s.options], (a, b) {
      final e = a.expiryTick.compareTo(b.expiryTick);
      if (e != 0) return e;
      final k = a.strike.compareTo(b.strike);
      return k != 0 ? k : a.type.compareTo(b.type);
    });
    void refresh(String _) => setState(() {});
    Widget series(BuildContext context, int i) {
      final o = rows[i];
      return ListTile(
        key: ValueKey('series-${o.id}'),
        contentPadding: EdgeInsets.zero,
        title: Text(
          '${o.underlyingId.replaceFirst(RegExp(r'^\w+:'), '')} '
          '${o.type} ${jsStr(o.strike)} · exp '
          '${math.max(0, ((o.expiryTick - s.tick) / 8).ceil())}d',
          maxLines: 1,
        ),
        subtitle: Text(
          'bid ${px(o.bid)} · ask ${px(o.ask)} · IV ${pct(o.iv, 0)}'
          ' · Δ ${jsFixed(o.delta, 2)}'
          '${o.held != 0 ? ' · held ${qty(o.held)}' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (side, label) in [('BUY', 'Buy'), ('SELL', 'Write')])
              TextButton(
                style: AppButton.small,
                onPressed: ok
                    ? () => _trade(
                        o.underlyingId,
                        o.type,
                        o.strike,
                        o.expiryTick,
                        side,
                        o.underlyingId,
                      )
                    : null,
                child: Text(label),
              ),
          ],
        ),
      );
    }

    return MinScroll(
      minHeight: 420,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Panel(
              children: [
                Text(
                  'New series',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Gap(
                  children: [
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String>(
                        key: const ValueKey('underlying'),
                        isExpanded: true,
                        initialValue: u.id,
                        items: [
                          for (final o in s.optionables)
                            DropdownMenuItem(
                              value: o.id,
                              child: Text(
                                o.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _und = v),
                      ),
                    ),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'CALL', label: Text('Call')),
                        ButtonSegment(value: 'PUT', label: Text('Put')),
                      ],
                      selected: {_type},
                      onSelectionChanged: (v) =>
                          setState(() => _type = v.first),
                    ),
                    SizedBox(
                      width: 90,
                      child: NumField(
                        controller: _contracts,
                        label: 'Contracts',
                        onChanged: refresh,
                      ),
                    ),
                    SizedBox(
                      width: 90,
                      child: NumField(
                        controller: _money,
                        label: '× spot',
                        onChanged: refresh,
                      ),
                    ),
                    SizedBox(
                      width: 90,
                      child: NumField(
                        controller: _days,
                        label: 'Days',
                        onChanged: refresh,
                      ),
                    ),
                    Text('K=${jsStr(strike)}'),
                    FilledButton(
                      onPressed: ok
                          ? () => _trade(
                              u.id,
                              _type,
                              strike,
                              expiry,
                              'BUY',
                              u.name,
                            )
                          : null,
                      child: const Text('Buy'),
                    ),
                    OutlinedButton(
                      onPressed: ok
                          ? () => _trade(
                              u.id,
                              _type,
                              strike,
                              expiry,
                              'SELL',
                              u.name,
                            )
                          : null,
                      child: const Text('Write'),
                    ),
                  ],
                ),
              ],
            ),
            if (rows.isEmpty) const Hint('No series open yet. Open one above.'),
            Expanded(
              child: PagedList(
                count: rows.length,
                rowHeight: 64,
                builder: series,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
