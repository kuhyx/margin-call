/// Balance sheet, positions and credit (port of Portfolio.tsx).
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class PortfolioTab extends StatefulWidget {
  const PortfolioTab({
    required this.s,
    required this.run,
    required this.onSelect,
    super.key,
  });
  final Snapshot s;
  final RunCommand run;

  /// Opens a position's market.
  final ValueChanged<String> onSelect;

  @override
  State<PortfolioTab> createState() => _PortfolioTabState();
}

class _PortfolioTabState extends State<PortfolioTab> {
  String? _lender;
  final _amount = TextEditingController(text: '100000');

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final p = s.player;
    final lenderIds = s.lenders.map((l) => l.id);
    final lender = lenderIds.contains(_lender)
        ? _lender
        : lenderIds.firstOrNull;
    final amount = parseNum(_amount.text) ?? 0;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Panel(
          children: [
            KvRow('Cash', money(p.cash), color: signColor(context, p.cash)),
            KvRow('Total assets', money(p.totalAssets)),
            KvRow('Total debt', money(p.totalDebt)),
            KvRow(
              'Equity',
              money(p.equity),
              color: signColor(context, p.equity),
            ),
            KvRow(
              'Margin ratio',
              p.totalAssets > 0 ? pct(p.marginRatio, 1) : '—',
            ),
            if (p.status != 'ACTIVE') KvRow('Account', p.status),
          ],
        ),
        const SectionTitle('Positions'),
        if (s.positions.isEmpty)
          const Hint('No positions yet. Pick a market and place an order.'),
        for (final pos in s.positions)
          ListTile(
            key: ValueKey('pos-${pos.id}'),
            contentPadding: EdgeInsets.zero,
            onTap: () => widget.onSelect(pos.id),
            title: Text('${pos.symbol}  ${qty(pos.qty)}'),
            subtitle: Text('avg ${px(pos.avgCost)} · last ${px(pos.price)}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  money(pos.pnl),
                  style: TextStyle(color: signColor(context, pos.pnl)),
                ),
                TextButton(
                  onPressed: () => widget.run(
                    OrderCommand(
                      MarketOrderLoose(
                        instrumentId: pos.id,
                        side: pos.qty > 0 ? 'SELL' : 'BUY',
                        qty: pos.qty.abs(),
                      ),
                    ),
                    'Close ${pos.symbol}',
                  ),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        const SectionTitle('Credit'),
        for (final l in s.loans)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${money(l.principal)} @ ${pct(l.rate)}'),
            subtitle: Text(l.id),
            trailing: TextButton(
              onPressed: () =>
                  widget.run(RepayLoanCommand(loanId: l.id), 'Repay ${l.id}'),
              child: const Text('Repay'),
            ),
          ),
        if (lender == null)
          const Hint('No bank lends in this scenario.')
        else
          Gap(
            children: [
              DropdownButton<String>(
                key: const ValueKey('lender'),
                value: lender,
                items: [
                  for (final b in s.lenders)
                    DropdownMenuItem(value: b.id, child: Text(b.name)),
                ],
                onChanged: (v) => setState(() => _lender = v),
              ),
              SizedBox(
                width: 140,
                child: NumField(
                  controller: _amount,
                  label: 'Amount',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              FilledButton(
                onPressed: amount > 0
                    ? () => widget.run(
                        BorrowCommand(
                          lenderAccountId: lender,
                          principal: amount,
                        ),
                        'Borrow',
                      )
                    : null,
                child: const Text('Borrow'),
              ),
            ],
          ),
      ],
    );
  }
}
