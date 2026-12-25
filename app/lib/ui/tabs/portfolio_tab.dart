/// Balance sheet, positions and credit (port of Portfolio.tsx).
library;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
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
    Widget position(BuildContext context, int i) {
      final pos = s.positions[i];
      return ListTile(
        key: ValueKey('pos-${pos.id}'),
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
              style: AppButton.small,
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
      );
    }

    return MinScroll(
      minHeight: 480,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Panel(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: KvRow(
                        'Cash',
                        money(p.cash),
                        color: signColor(context, p.cash),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: KvRow(
                        'Equity',
                        money(p.equity),
                        color: signColor(context, p.equity),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: KvRow('Assets', money(p.totalAssets))),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(child: KvRow('Debt', money(p.totalDebt))),
                  ],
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
            Expanded(
              child: PagedList(
                count: s.positions.length,
                rowHeight: 64,
                builder: position,
              ),
            ),
            const SectionTitle('Credit'),
            PagedList(
              count: s.loans.length,
              rowHeight: 64,
              maxRows: 2,
              builder: (context, i) {
                final l = s.loans[i];
                return ListTile(
                  title: Text('${money(l.principal)} @ ${pct(l.rate)}'),
                  subtitle: Text(l.id),
                  trailing: TextButton(
                    style: AppButton.small,
                    onPressed: () => widget.run(
                      RepayLoanCommand(loanId: l.id),
                      'Repay ${l.id}',
                    ),
                    child: const Text('Repay'),
                  ),
                );
              },
            ),
            if (lender == null)
              const Hint('No bank lends in this scenario.')
            else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: const ValueKey('lender'),
                      initialValue: lender,
                      isExpanded: true,
                      items: [
                        for (final b in s.lenders)
                          DropdownMenuItem(
                            value: b.id,
                            child: Text(
                              b.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _lender = v),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(
                    width: 110,
                    child: NumField(
                      controller: _amount,
                      label: 'Amount',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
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
        ),
      ),
    );
  }
}
