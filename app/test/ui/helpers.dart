// Shared harness for the UI widget tests.
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:material_ui/material_ui.dart';

/// A tall surface so that every ListView child is built without scrolling.
void tallView(WidgetTester tester, {double height = 6000}) {
  tester.view.physicalSize = Size(1000, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps [child] inside a themed MaterialApp + Scaffold.
Future<void> pumpBody(
  WidgetTester tester,
  Widget child, {
  bool dark = false,
}) async {
  tallView(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? buildDarkTheme() : buildLightTheme(),
      home: Scaffold(body: child),
    ),
  );
}

/// Builds scenario [id] and returns the world.
WorldState world(String id) => getScenario(id)!.build(null);

/// Snapshot of [w] with [selected] instrument.
Snapshot snap(WorldState w, [String? selected]) => makeSnapshot(w, selected);

/// Records the commands a tab sends.
class Runs {
  final commands = <Command>[];
  final labels = <String>[];

  void call(Command c, String label) {
    commands.add(c);
    labels.add(label);
  }
}

/// Taps the dropdown with [key], then the menu entry [text].
Future<void> pickDropdown(WidgetTester tester, Key key, String text) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

/// Types [text] into the TextField labelled [label].
Future<void> typeInto(WidgetTester tester, String label, String text) async {
  await tester.enterText(find.widgetWithText(TextField, label), text);
  await tester.pump();
}

/// The `onPressed` of the button whose label is [text] (null = disabled).
VoidCallback? pressedOf(WidgetTester tester, String text) {
  final b = tester.widget<ButtonStyleButton>(
    find.ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    ),
  );
  return b.onPressed;
}
