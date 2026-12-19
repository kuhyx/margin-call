/// Pick a crisis or continue a save (port of ScenarioPicker.tsx).
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/free_play.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class PickerScreen extends StatelessWidget {
  const PickerScreen({
    required this.saves,
    required this.onPick,
    required this.onLoad,
    super.key,
  });
  final List<SaveSlot> saves;
  final ValueChanged<String> onPick;
  final ValueChanged<String> onLoad;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    return Scaffold(
      body: SafeArea(
        child: FitBox(
          children: [
            Text('Margin Call', style: t.headlineMedium),
            const Hint('Pick a crisis. Trade through it, or cause it.'),
            if (saves.isNotEmpty) ...[
              const SectionTitle('Continue a saved game'),
              PagedList(
                count: saves.length,
                rowHeight: 48,
                maxRows: 2,
                builder: (context, i) {
                  final s = saves[i];
                  return ListTile(
                    key: ValueKey('continue-${s.slot}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.restore),
                    title: Text(s.slot),
                    subtitle: Text(_when(s.savedAt)),
                    onTap: () => onLoad(s.slot),
                  );
                },
              ),
            ],
            const SectionTitle('Scenarios'),
            for (final s in scenarios)
              Card(
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: InkWell(
                  key: ValueKey('scenario-${s.id}'),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: () => onPick(s.id),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(s.name, style: t.titleMedium)),
                            Text(
                              '${s.year} · '
                              '${(s.durationTicks / ticksPerDay).round()} days',
                              style: t.labelMedium?.copyWith(color: primary),
                            ),
                          ],
                        ),
                        Text(
                          s.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SectionTitle('Free play'),
            const Hint('No crisis scripted: pick a country and trade.'),
            Gap(
              children: [
                for (final c in freeCountries)
                  OutlinedButton(
                    key: ValueKey('free-${c.id}'),
                    onPressed: () => onPick(freePlayId(c.id)),
                    child: Text(c.name),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// `2026-12-19T20:31:05.123Z` -> `2026-12-19 20:31`.
String _when(String iso) {
  final s = iso.replaceFirst('T', ' ');
  return s.length > 16 ? s.substring(0, 16) : s;
}
