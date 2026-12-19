/// Pick a crisis or continue a save (port of ScenarioPicker.tsx).
library;

import 'package:margin_call/engine/engine.dart';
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
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            Text('Margin Call', style: t.headlineLarge),
            const Hint('Pick a crisis. Trade through it, or cause it.'),
            if (saves.isNotEmpty) ...[
              const SectionTitle('Continue a saved game'),
              for (final s in saves)
                ListTile(
                  key: ValueKey('continue-${s.slot}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore),
                  title: Text(s.slot),
                  subtitle: Text(_when(s.savedAt)),
                  onTap: () => onLoad(s.slot),
                ),
            ],
            const SectionTitle('Scenarios'),
            for (final s in scenarios)
              Card(
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                child: InkWell(
                  key: ValueKey('scenario-${s.id}'),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: () => onPick(s.id),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s.year}', style: t.labelMedium),
                        Text(s.name, style: t.titleLarge),
                        const SizedBox(height: AppSpacing.xs),
                        Text(s.description),
                        for (final o in s.objectives)
                          Hint('• ${o.description}'),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          '${(s.durationTicks / ticksPerDay).round()} '
                          'trading days · Play',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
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
