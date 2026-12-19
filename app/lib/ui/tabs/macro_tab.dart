/// Economies, crisis counters and the news wire (port of MacroPanel.tsx +
/// NewsFeed.tsx).
library;

import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class MacroTab extends StatelessWidget {
  const MacroTab({required this.s, super.key});
  final Snapshot s;

  @override
  Widget build(BuildContext context) {
    final counters = s.counters.entries.where((e) => e.value > 0).toList();
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        for (final e in s.economies)
          Panel(
            children: [
              Text(
                '${e.name} · ${e.currency}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              KvRow('Base rate', pct(e.baseRate)),
              KvRow('Inflation', pct(e.inflation)),
              KvRow(
                'Output gap',
                pct(e.outputGap),
                color: signColor(context, e.outputGap),
              ),
            ],
          ),
        const Hint(
          'Base rate follows the Taylor rule: '
          'r = r* + π + 0.5(π − π*) + 0.5·gap.',
        ),
        if (counters.isNotEmpty) ...[
          const SectionTitle('Crisis counters'),
          Gap(
            children: [
              for (final c in counters)
                Chip(label: Text('${c.key}: ${qty(c.value.toDouble())}')),
            ],
          ),
        ],
        const SectionTitle('News wire'),
        if (s.events.isEmpty) const Hint('Quiet so far.'),
        for (final e in s.events)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              e.severity == 'critical'
                  ? Icons.warning_amber
                  : e.severity == 'warn'
                  ? Icons.error_outline
                  : Icons.info_outline,
              color: e.severity == 'info' ? null : scheme.error,
            ),
            title: Text(e.headline),
            subtitle: Text('${e.date} · ${e.type}'),
          ),
      ],
    );
  }
}
