import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/app.dart';
import 'package:margin_call/ui/controller.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:margin_call/ui/screens/game_screen.dart';
import 'package:margin_call/ui/tabs/corporate_tab.dart';
import 'package:margin_call/ui/widgets/order_ticket.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

Future<SaveStore> store([Map<String, Object> init = const {}]) async {
  SharedPreferences.setMockInitialValues(init);
  return SaveStore(
    await SharedPreferences.getInstance(),
    () => DateTime.utc(2026, 12, 19, 20, 31),
  );
}

Future<void> startApp(WidgetTester t, SaveStore s) async {
  tallView(t);
  await t.pumpWidget(MarginCallApp(store: s));
}

Future<void> openGame(WidgetTester t, String id) async {
  await t.tap(find.byKey(ValueKey('scenario-$id')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('picker lists scenarios; pick one; back to menu', (t) async {
    await startApp(t, await store());
    expect(find.text('Margin Call'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    for (final s in scenarios) {
      expect(find.text(s.name), findsOneWidget);
    }
    await openGame(t, 'crash-1929');
    expect(find.byType(GameScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    expect(find.text('Margin Call'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('free-UK')));
    await t.pumpAndSettle();
    expect(find.text('Free play · United Kingdom'), findsOneWidget);
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
  });

  testWidgets('tabs, stepping, speeds, play/pause, command snacks', (t) async {
    await startApp(t, await store());
    await openGame(t, 'crash-1929');
    for (final (label, expected) in [
      ('Portfolio', find.text('Positions')),
      ('Corporate', find.byType(Incorporate)),
      ('Options', find.text('Unavailable')),
      ('Macro', find.text('News')),
      ('Markets', find.byType(OrderTicket)),
    ]) {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
      expect(expected, findsOneWidget, reason: label);
    }
    await t.tap(find.text('+1h'));
    await t.pump();
    await t.tap(find.text('+1d'));
    await t.pump();
    expect(find.text('2×'), findsOneWidget);
    for (final label in ['4×', '8×', '1×', '2×']) {
      await t.tap(find.byKey(const ValueKey('speed')));
      await t.pump();
      expect(find.text(label), findsOneWidget);
    }
    await t.tap(find.byTooltip('Play'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(pressedOf(t, '+1h'), isNull);
    await t.tap(find.byTooltip('Pause'));
    await t.pump();
    expect(find.byTooltip('Play'), findsOneWidget);
    // A good order and a rejected one.
    // BUS has no sellers: the ticket says so instead of sending.
    await t.tap(find.text('Buy').first);
    await t.pump();
    expect(find.textContaining('Sellers: 0'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('watch-EQ:RCA')));
    await t.pumpAndSettle();
    await t.tap(find.text('Buy').first);
    await t.pump();
    expect(find.textContaining('MARKET: '), findsOneWidget);
    await t.tap(find.text('Corporate').last);
    await t.pumpAndSettle();
    await typeInto(t, 'Capital', '1e15');
    await t.tap(find.text('Incorporate'));
    await t.pumpAndSettle();
    expect(find.textContaining('✗ Incorporate RAID:'), findsOneWidget);
    // Picking another market from the watch list.
    await t.tap(find.text('Markets').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('watch-EQ:USS')));
    await t.pumpAndSettle();
    expect(find.textContaining('USS · '), findsOneWidget);
    // Menu while playing pauses.
    await t.tap(find.byTooltip('Play'));
    await t.pump();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    expect(find.text('Margin Call'), findsOneWidget);
  });

  testWidgets('save, overwrite, delete, continue a save', (t) async {
    final s = await store();
    await startApp(t, s);
    await openGame(t, 'negative-oil-2020');
    await t.tap(find.text('+1d'));
    await t.pump();
    await t.tap(find.byTooltip('Saves'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('slot-mine')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('slot-name')), '  ');
    await t.pump();
    expect(pressedOf(t, 'Save'), isNull);
    await t.enterText(find.byKey(const ValueKey('slot-name')), 'mine');
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.text('Saved "mine"'), findsOneWidget);
    expect(find.byKey(const ValueKey('slot-mine')), findsOneWidget);
    expect(find.textContaining('2026-12-19 20:31:00 · '), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('slot-name')), 'b');
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    await t.tap(find.text('Overwrite…').first);
    await t.pump();
    await t.tap(find.byTooltip('Delete').last);
    await t.pumpAndSettle();
    expect(s.list(), hasLength(1));
    final kept = s.list().single.slot;
    await t.tap(find.text('Load'));
    await t.pumpAndSettle();
    expect(find.byType(GameScreen), findsOneWidget);
    expect(find.text('Saves'), findsNothing);
    // Back to the picker: the save is listed and continues.
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('2026-12-19 20:31'), findsOneWidget);
    await t.tap(find.byKey(ValueKey('continue-$kept')));
    await t.pumpAndSettle();
    expect(find.byType(GameScreen), findsOneWidget);
  });

  testWidgets('empty and corrupt saves toast on the picker', (t) async {
    final s = await store({
      'margin-call:save:bad': '{',
      'margin-call:save:bad:meta': 'x',
      'margin-call:save:gone': '{',
    });
    await startApp(t, s);
    await t.tap(find.byKey(const ValueKey('continue-bad')));
    await t.pump();
    expect(find.textContaining('Failed "bad"'), findsOneWidget);
    await s.remove('gone'); // deleted elsewhere after the list was drawn
    await t.tap(find.byKey(const ValueKey('continue-gone')));
    await t.pump();
    expect(find.text('Empty: "gone"'), findsOneWidget);
  });

  testWidgets('end of scenario: banner, controls off, menu', (t) async {
    final sim = SimController()..loadScenario('negative-oil-2020');
    final w = sim.world!;
    w.tick = w.durationTicks;
    w.accounts[w.entities[w.playerEntityId]!.accountId]!
      ..status = 'LIQUIDATING'
      ..cash = -10;
    sim.advance(0);
    var exits = 0;
    tallView(t);
    await t.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: GameScreen(sim: sim, onSaves: () {}, onExit: () => exits++),
      ),
    );
    expect(find.textContaining('Over: ✓ '), findsOneWidget);
    expect(find.text('LIQUIDATING'), findsOneWidget);
    expect(
      t.widget<IconButton>(find.byKey(const ValueKey('play'))).onPressed,
      isNull,
    );
    expect(pressedOf(t, '+1d'), isNull);
    await t.tap(find.text('Menu'));
    expect(exits, 1);
    sim
      ..loadScenario('free-US')
      ..advance(sim.world!.durationTicks);
    await t.pump();
    expect(find.textContaining('Over: ✓ '), findsNothing);
    expect(find.textContaining('Over: '), findsOneWidget);
    sim.dispose();
  });
}
