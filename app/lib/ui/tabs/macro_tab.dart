/// Economies, crisis counters and the news wire (port of MacroPanel.tsx +
/// NewsFeed.tsx).
library;

import 'package:design_system/design_system.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class MacroTab extends StatefulWidget {
  const MacroTab({required this.s, super.key});
  final Snapshot s;

  @override
  State<MacroTab> createState() => _MacroTabState();
}

class _MacroTabState extends State<MacroTab> {
  String _view = 'economy';

  Widget _economy(BuildContext context) {
    final s = widget.s;
    final counters = s.counters.entries.where((e) => e.value > 0).toList();
    return ScrollColumn(
      padding: EdgeInsets.zero,
      children: [
        for (final e in s.economies)
          Panel(
            children: [
              Text(
                '${e.name} · ${e.currency}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              KvRow('Rate', pct(e.baseRate)),
              KvRow('Inflation', pct(e.inflation)),
              KvRow(
                'Output',
                pct(e.outputGap),
                color: signColor(context, e.outputGap),
              ),
              if (e.fx case final fx?) ..._fx(context, e, fx),
            ],
          ),
        const Hint('Taylor: r = r* + π + 0.5(π − π*) + 0.5·y'),
        if (counters.isNotEmpty) ...[
          const SectionTitle('Counters'),
          Gap(
            children: [
              for (final c in counters)
                AppPill('${c.key}: ${qty(c.value.toDouble())}'),
            ],
          ),
        ],
      ],
    );
  }

  /// A currency's regime: its band and reserves while pegged.
  List<Widget> _fx(BuildContext context, Economy e, FxRegimeState fx) {
    if (fx.regime == 'FREE_FLOATING') {
      return [KvRow('Currency', fx.snapped ? 'broken' : 'floating')];
    }
    final left = fx.initialReserves > 0
        ? fx.reserves / fx.initialReserves
        : 1.0;
    return [
      KvRow('Band', '${px(fx.floorPrice)} – ${px(fx.ceilingPrice)}'),
      // Short sales of the pegged currency drain these; the tip says so.
      AppTip(
        word: 'Short',
        demo: AppDemo.remove,
        child: KvRow(
          'Reserves',
          '${big(fx.reserves)} (${pct(left, 0)})',
          color: left < 0.5 ? Theme.of(context).colorScheme.error : null,
        ),
      ),
      if (e.policyMode == 'PEG_DEFENSE')
        KvRow(
          'Defense',
          pct(e.baseRate),
          color: Theme.of(context).colorScheme.error,
        ),
    ];
  }

  Widget _news(BuildContext context) {
    final events = widget.s.events;
    final scheme = Theme.of(context).colorScheme;
    if (events.isEmpty) return const Hint('Quiet');
    return PagedList(
      count: events.length,
      rowHeight: 64,
      builder: (context, i) {
        final e = events[i];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            e.severity == 'critical'
                ? Icons.warning_amber
                : e.severity == 'warn'
                ? Icons.error_outline
                : Icons.info_outline,
            color: e.severity == 'info' ? null : scheme.error,
          ),
          title: Text(e.headline, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${e.date} · ${e.type}', maxLines: 1),
        );
      },
    );
  }

  Widget _goals(BuildContext context) {
    final s = widget.s;
    final success = Theme.of(context).extension<AppStatusColors>()!.success;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ScrollColumn(
      padding: EdgeInsets.zero,
      children: [
        if (s.objectives.isEmpty)
          const Hint('Sandbox')
        else
          Hint(
            '✓ ${s.objectives.where((o) => o.reached).length}/'
            '${s.objectives.length}',
          ),
        for (final o in s.objectives)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              o.reached ? Icons.check_circle : Icons.radio_button_unchecked,
              color: o.reached ? success : muted,
            ),
            title: Text(o.description),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(AppSpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'economy', label: Text('Economy')),
            ButtonSegment(value: 'news', label: Text('News')),
            ButtonSegment(value: 'goals', label: Text('Goals')),
          ],
          selected: {_view},
          onSelectionChanged: (v) => setState(() => _view = v.first),
        ),
        const SizedBox(height: AppSpacing.sm),
        Expanded(
          child: switch (_view) {
            'economy' => _economy(context),
            'news' => _news(context),
            _ => _goals(context),
          },
        ),
      ],
    ),
  );
}
