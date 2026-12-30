// Every screen draws on a Pixel 6a (411 x 891 logical px) with no overflow.
// Controls keep their size: what does not fit scrolls.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/app.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2340);
  t.view.devicePixelRatio = 2.625;
  addTearDown(t.view.reset);
}

void noOverflow(WidgetTester t, String where) {
  final e = t.takeException();
  expect(
    e,
    isNull,
    reason: '$where: ${e is FlutterError ? e.toStringDeep() : e}',
  );
}

/// The bank's field has a line of its own, so its name is not cut.
void lenderFits(WidgetTester t, String where) {
  final lender = find.byKey(const ValueKey('lender'));
  if (lender.evaluate().isEmpty) return;
  final names = find.descendant(of: lender, matching: find.byType(RichText));
  for (final name in t.renderObjectList<RenderParagraph>(names)) {
    expect(name.didExceedMaxLines, isFalse, reason: where);
  }
}

void main() {
  final ids = [for (final s in scenarios) s.id, 'free-US'];
  testWidgets('picker and every tab of every scenario draws', (t) async {
    phone(t);
    SharedPreferences.setMockInitialValues({});
    final store = SaveStore(await SharedPreferences.getInstance());
    await store.write('a', 'x');
    await store.write('b', 'y');
    await store.write('c', 'z');
    await t.pumpWidget(MarginCallApp(store: store));
    noOverflow(t, 'picker');
    for (final id in ids) {
      final key = id.startsWith('free-') ? id : 'scenario-$id';
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey(key)));
      await t.pumpAndSettle();
      await t.tap(find.text('+1d'));
      await t.pump();
      for (final tab in ['Markets', 'Portfolio', 'Corporate', 'Options']) {
        await t.tap(find.text(tab).last);
        await t.pumpAndSettle();
        noOverflow(t, '$id $tab');
        if (tab == 'Portfolio') lenderFits(t, id);
      }
      await t.tap(find.text('Markets').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Book'));
      await t.pumpAndSettle();
      noOverflow(t, '$id book');
      await t.tap(find.text('Macro').last);
      await t.pumpAndSettle();
      for (final view in ['Economy', 'News', 'Goals']) {
        await t.tap(find.text(view));
        await t.pumpAndSettle();
        noOverflow(t, '$id $view');
      }
      await t.tap(find.byTooltip('Saves'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '$id saves');
      await t.tapAt(const Offset(200, 40));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Menu'));
      await t.pumpAndSettle();
    }
  });
}
