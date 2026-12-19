/// The in-game screen: clock + controls on top, five tabs at the bottom
/// (port of App.tsx + TopBar.tsx, laid out for a phone).
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/controller.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:margin_call/ui/tabs/corporate_tab.dart';
import 'package:margin_call/ui/tabs/macro_tab.dart';
import 'package:margin_call/ui/tabs/markets_tab.dart';
import 'package:margin_call/ui/tabs/options_tab.dart';
import 'package:margin_call/ui/tabs/portfolio_tab.dart';
import 'package:margin_call/ui/theme.dart';
import 'package:margin_call/ui/widgets/common.dart';
import 'package:material_ui/material_ui.dart';

class GameScreen extends StatefulWidget {
  const GameScreen({
    required this.sim,
    required this.onSaves,
    required this.onExit,
    super.key,
  });
  final SimController sim;
  final VoidCallback onSaves;
  final VoidCallback onExit;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  int _tab = 0;

  void _run(Command c, String label) {
    final r = widget.sim.run(c);
    final text = switch (r) {
      CommandOk() => '$label: done',
      CommandErr(:final error) => '$label failed: $error',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _select(String id) {
    widget.sim.select(id);
    setState(() => _tab = 0);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.sim,
    builder: (context, _) {
      final s = widget.sim.snapshot!;
      final body = switch (_tab) {
        0 => MarketsTab(s: s, run: _run, onSelect: _select),
        1 => PortfolioTab(s: s, run: _run, onSelect: _select),
        2 => CorporateTab(s: s, run: _run),
        3 => OptionsTab(s: s, run: _run),
        _ => MacroTab(s: s),
      };
      return Scaffold(
        appBar: AppBar(
          title: Text(s.scenarioName, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: 'Save / Load',
              onPressed: widget.onSaves,
              icon: const Icon(Icons.save_outlined),
            ),
            IconButton(
              tooltip: 'Menu',
              onPressed: () {
                widget.sim.pause();
                widget.onExit();
              },
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        body: Column(
          children: [
            TopBar(s: s, sim: widget.sim),
            if (s.done)
              MaterialBanner(
                content: Text(
                  'Scenario over. '
                  '${s.objectives.where((o) => o.reached).length} of '
                  '${s.objectives.length} crisis milestones hit.',
                ),
                actions: [
                  TextButton(
                    onPressed: widget.onExit,
                    child: const Text('Menu'),
                  ),
                ],
              ),
            Expanded(child: body),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.candlestick_chart),
              label: 'Markets',
            ),
            NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              label: 'Portfolio',
            ),
            NavigationDestination(
              icon: Icon(Icons.apartment),
              label: 'Corporate',
            ),
            NavigationDestination(
              icon: Icon(Icons.functions),
              label: 'Options',
            ),
            NavigationDestination(icon: Icon(Icons.public), label: 'Macro'),
          ],
        ),
      );
    },
  );
}

class TopBar extends StatelessWidget {
  const TopBar({required this.s, required this.sim, super.key});
  final Snapshot s;
  final SimController sim;

  @override
  Widget build(BuildContext context) {
    final p = s.player;
    final running = sim.running;
    final scheme = Theme.of(context).colorScheme;
    final success = Theme.of(context).extension<AppStatusColors>()!.success;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(s.date, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: LinearProgressIndicator(
                    value: s.tick / (s.maxTicks < 1 ? 1 : s.maxTicks),
                  ),
                ),
              ],
            ),
            Gap(
              children: [
                if (running)
                  FilledButton.icon(
                    onPressed: sim.pause,
                    icon: const Icon(Icons.pause),
                    label: const Text('Pause'),
                  )
                else
                  FilledButton.icon(
                    onPressed: s.done ? null : sim.play,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play'),
                  ),
                OutlinedButton(
                  onPressed: running || s.done ? null : () => sim.advance(1),
                  child: const Text('+1h'),
                ),
                OutlinedButton(
                  onPressed: running || s.done ? null : () => sim.advance(8),
                  child: const Text('+1d'),
                ),
                for (final (label, tps) in speeds)
                  ChoiceChip(
                    label: Text(label),
                    selected: sim.tps == tps,
                    onSelected: (_) => sim.setSpeed(tps),
                  ),
              ],
            ),
            Wrap(
              spacing: AppSpacing.md,
              children: [
                Text(
                  'Cash ${money(p.cash)}',
                  style: TextStyle(color: signColor(context, p.cash)),
                ),
                Text(
                  'Net worth ${money(p.equity)}',
                  style: TextStyle(color: signColor(context, p.equity)),
                ),
                Text(
                  'Margin '
                  '${p.totalAssets > 0 ? pct(p.marginRatio, 1) : '—'}',
                  style: TextStyle(
                    color: p.marginRatio < 0.3 && p.totalDebt > 0
                        ? scheme.error
                        : null,
                  ),
                ),
                if (p.status != 'ACTIVE')
                  Text(p.status, style: TextStyle(color: scheme.error)),
              ],
            ),
            Wrap(
              spacing: AppSpacing.md,
              children: [
                for (final o in s.objectives)
                  Text(
                    '${o.reached ? '✔' : '○'} ${o.description}',
                    style: TextStyle(
                      fontSize: AppTextSize.label,
                      color: o.reached ? success : scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
