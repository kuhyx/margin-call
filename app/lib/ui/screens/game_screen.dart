/// The in-game screen: clock + controls on top, five tabs at the bottom
/// (port of App.tsx + TopBar.tsx, laid out for a phone).
library;

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/controller.dart';
import 'package:margin_call/ui/format.dart';
import 'package:margin_call/ui/order_report.dart';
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
    final text = reportResult(label, widget.sim.run(c));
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
                  s.objectives.isEmpty
                      ? 'Game over. Net worth ${money(s.player.equity)}.'
                      : 'Scenario over. '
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
    return Material(
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton.filled(
                  key: const ValueKey('play'),
                  tooltip: running ? 'Pause' : 'Play',
                  visualDensity: VisualDensity.compact,
                  onPressed: running
                      ? sim.pause
                      : s.done
                      ? null
                      : sim.play,
                  icon: Icon(running ? Icons.pause : Icons.play_arrow),
                ),
                TextButton(
                  onPressed: running || s.done ? null : () => sim.advance(1),
                  child: const Text('+1h'),
                ),
                TextButton(
                  onPressed: running || s.done ? null : () => sim.advance(8),
                  child: const Text('+1d'),
                ),
                TextButton(
                  key: const ValueKey('speed'),
                  onPressed: () => sim.setSpeed(nextSpeed(sim.tps)),
                  child: Text(speedLabel(sim.tps)),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(s.date, overflow: TextOverflow.ellipsis),
                      LinearProgressIndicator(
                        value: s.tick / (s.maxTicks < 1 ? 1 : s.maxTicks),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cash ${money(p.cash)}',
                    style: TextStyle(color: signColor(context, p.cash)),
                  ),
                ),
                Expanded(
                  child: Text(
                    'Net ${money(p.equity)}',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: signColor(context, p.equity)),
                  ),
                ),
                Expanded(
                  child: Text(
                    p.status != 'ACTIVE' ? p.status : 'Margin ${_margin(p)}',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color:
                          p.status != 'ACTIVE' ||
                              (p.marginRatio < 0.3 && p.totalDebt > 0)
                          ? scheme.error
                          : null,
                    ),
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

String _margin(PlayerRow p) => p.totalAssets > 0 ? pct(p.marginRatio, 1) : '—';
