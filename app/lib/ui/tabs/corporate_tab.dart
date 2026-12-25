/// Companies, raids and corporate actions (port of CorporatePanel.tsx).
library;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

const jurisdictionLabels = <(String, String)>[
  ('ONSHORE_HIGH_TAX', 'Onshore (high tax)'),
  ('HOLDING_HAVEN', 'Holding haven'),
  ('OFFSHORE_HAVEN', 'Offshore haven'),
];

class CorporateTab extends StatefulWidget {
  const CorporateTab({required this.s, required this.run, super.key});
  final Snapshot s;
  final RunCommand run;

  @override
  State<CorporateTab> createState() => _CorporateTabState();
}

class _CorporateTabState extends State<CorporateTab> {
  String? _focus;

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final co = s.companies.where((c) => c.id == _focus).firstOrNull;
    return ScrollColumn(
      children: [
        for (final c in s.companies)
          ListTile(
            key: ValueKey('co-${c.id}'),
            selected: c.id == _focus,
            onTap: () => setState(() => _focus = c.id),
            title: Text('${c.ticker} · ${c.name}'),
            subtitle: Text(
              [
                if (c.status == 'ACTIVE') c.kind else c.status,
                if (c.controlled) 'controlled',
                if (c.stake > 0) 'your stake ${pct(c.stake, 1)}',
              ].join(' · '),
            ),
            trailing: Text(px(c.price)),
          ),
        ListTile(
          key: const ValueKey('co-new'),
          selected: co == null,
          leading: const Icon(Icons.add_business_outlined),
          title: const Text('New company'),
          onTap: () => setState(() => _focus = null),
        ),
        if (co != null)
          CompanyActions(key: ValueKey(co.id), co: co, s: s, run: widget.run)
        else
          Incorporate(run: widget.run),
      ],
    );
  }
}

class CompanyActions extends StatefulWidget {
  const CompanyActions({
    required this.co,
    required this.s,
    required this.run,
    super.key,
  });
  final CompanyRow co;
  final Snapshot s;
  final RunCommand run;

  @override
  State<CompanyActions> createState() => _CompanyActionsState();
}

class _CompanyActionsState extends State<CompanyActions> {
  late final _tenderPx = TextEditingController(text: px(widget.co.price * 1.3));
  late final _tenderQty = TextEditingController(
    text: jsStr(jsRound(widget.co.shares * 0.51)),
  );
  late final _dps = TextEditingController(text: jsStr(widget.co.dps));
  final _debt = TextEditingController(text: '1000000');
  final _strip = TextEditingController(text: '0.25');
  String? _target;
  String _action = 'dividend';

  @override
  void dispose() {
    for (final c in [_tenderPx, _tenderQty, _dps, _debt, _strip]) {
      c.dispose();
    }
    super.dispose();
  }

  double _n(TextEditingController c) => parseNum(c.text) ?? 0;

  @override
  Widget build(BuildContext context) {
    final co = widget.co;
    final run = widget.run;
    final others = [
      for (final c in widget.s.companies)
        if (c.id != co.id && c.status == 'ACTIVE' && !c.controlled) c,
    ];
    final tgt = others.any((o) => o.id == _target)
        ? _target!
        : others.firstOrNull?.id;
    final action = _action == 'merger' && tgt == null ? 'dividend' : _action;
    return Panel(
      children: [
        Text(co.name, style: Theme.of(context).textTheme.titleMedium),
        KvRow('Shares out', qty(co.shares)),
        KvRow('Company cash', money(co.cash)),
        KvRow('Dividend / qtr', px(co.dps)),
        if (!co.controlled && co.status == 'ACTIVE') ...[
          const SectionTitle('Tender offer'),
          Gap(
            children: [
              SizedNum(_tenderPx, 'Price / share'),
              SizedNum(_tenderQty, 'Max shares', width: 140),
              FilledButton(
                onPressed: () => run(
                  TenderOfferCommand(
                    targetCompanyId: co.id,
                    price: _n(_tenderPx),
                    maxShares: _n(_tenderQty),
                  ),
                  'Tender for ${co.ticker}',
                ),
                child: const Text('Launch'),
              ),
            ],
          ),
        ],
        if (co.controlled) ...[
          const SizedBox(height: AppSpacing.sm),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 'dividend', label: Text('Dividend')),
              const ButtonSegment(value: 'debt', label: Text('Debt')),
              const ButtonSegment(value: 'strip', label: Text('Strip')),
              if (tgt != null)
                const ButtonSegment(value: 'merger', label: Text('Merger')),
            ],
            selected: {action},
            onSelectionChanged: (v) => setState(() => _action = v.first),
          ),
          if (action == 'dividend')
            Gap(
              children: [
                SizedNum(_dps, 'Per share'),
                OutlinedButton(
                  onPressed: () => run(
                    SetDividendCommand(companyId: co.id, dps: _n(_dps)),
                    'Set dividend',
                  ),
                  child: const Text('Set'),
                ),
                OutlinedButton(
                  onPressed: () => run(
                    SetDividendCommand(
                      companyId: co.id,
                      dps: _n(_dps),
                      special: true,
                    ),
                    'Special dividend',
                  ),
                  child: const Text('Pay special'),
                ),
              ],
            ),
          if (action == 'debt')
            Gap(
              children: [
                SizedNum(_debt, 'Amount', width: 140),
                OutlinedButton(
                  onPressed: () => run(
                    IssueDebtCommand(
                      companyId: co.id,
                      amount: _n(_debt),
                      form: 'BOND',
                      years: 5,
                    ),
                    'Issue bond',
                  ),
                  child: const Text('5y bond'),
                ),
                OutlinedButton(
                  onPressed: () => run(
                    IssueDebtCommand(
                      companyId: co.id,
                      amount: _n(_debt),
                      form: 'LOAN',
                      years: 3,
                      kind: 'LBO',
                    ),
                    'LBO loan',
                  ),
                  child: const Text('LBO loan'),
                ),
              ],
            ),
          if (action == 'strip')
            Gap(
              children: [
                SizedNum(_strip, 'Fraction 0–1'),
                OutlinedButton(
                  onPressed: () => run(
                    StripAssetsCommand(companyId: co.id, fraction: _n(_strip)),
                    'Strip assets',
                  ),
                  child: const Text('Sell off'),
                ),
              ],
            ),
          if (action == 'merger' && tgt != null)
            Gap(
              children: [
                SizedBox(
                  width: 140,
                  child: DropdownButtonFormField<String>(
                    key: const ValueKey('merger-target'),
                    initialValue: tgt,
                    items: [
                      for (final o in others)
                        DropdownMenuItem(value: o.id, child: Text(o.ticker)),
                    ],
                    onChanged: (v) => setState(() => _target = v),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => run(
                    LeveragedMergerCommand(
                      shellCompanyId: co.id,
                      targetCompanyId: tgt,
                    ),
                    'Leveraged merger',
                  ),
                  child: const Text('Merge'),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class Incorporate extends StatefulWidget {
  const Incorporate({required this.run, super.key});
  final RunCommand run;

  @override
  State<Incorporate> createState() => _IncorporateState();
}

class _IncorporateState extends State<Incorporate> {
  final _name = TextEditingController(text: 'Raider Holdings');
  final _ticker = TextEditingController(text: 'RAID');
  final _cap = TextEditingController(text: '250000');
  String _jur = 'HOLDING_HAVEN';

  @override
  void dispose() {
    _name.dispose();
    _ticker.dispose();
    _cap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Panel(
    children: [
      Text(
        'Incorporate a company',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      Gap(
        children: [
          SizedBox(
            width: 200,
            child: TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
          ),
          SizedBox(
            width: 100,
            child: TextField(
              controller: _ticker,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Ticker'),
            ),
          ),
          SizedBox(
            width: 200,
            child: DropdownButtonFormField<String>(
              key: const ValueKey('jurisdiction'),
              isExpanded: true,
              initialValue: _jur,
              items: [
                for (final (id, label) in jurisdictionLabels)
                  DropdownMenuItem(
                    value: id,
                    child: Text(label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _jur = v!),
            ),
          ),
          SizedNum(_cap, 'Initial capital', width: 140),
          FilledButton(
            onPressed: () {
              final ticker = _ticker.text.trim().toUpperCase();
              widget.run(
                IncorporateCommand(
                  name: _name.text.trim(),
                  ticker: ticker,
                  jurisdiction: _jur,
                  kind: 'HOLDING',
                  initialCapital: parseNum(_cap.text) ?? 0,
                ),
                'Incorporate $ticker',
              );
            },
            child: const Text('Incorporate'),
          ),
        ],
      ),
    ],
  );
}
