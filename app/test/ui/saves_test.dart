import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/ui/saves.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('write, list newest first, read, remove', () async {
    SharedPreferences.setMockInitialValues({'other': 'x'});
    final prefs = await SharedPreferences.getInstance();
    var t = DateTime.utc(2026, 12, 19, 20);
    final store = SaveStore(prefs, () => t);
    expect(store.list(), isEmpty);
    await store.write('a', 'aaaa');
    t = t.add(const Duration(hours: 1));
    await store.write('b', 'bb');
    final list = store.list();
    expect(list.map((s) => s.slot), ['b', 'a']);
    expect(list.first.savedAt, '2026-12-19T21:00:00.000Z');
    expect(list.last.size, 4);
    expect(store.read('a'), 'aaaa');
    expect(store.read('zz'), isNull);
    await store.remove('a');
    expect(store.list().map((s) => s.slot), ['b']);
    expect(store.read('a'), isNull);
  });

  test('a slot without meta lists with an empty time', () async {
    SharedPreferences.setMockInitialValues({'margin-call:save:old': 'x'});
    final store = await SaveStore.open();
    final s = store.list().single;
    expect(s.slot, 'old');
    expect(s.savedAt, '');
    expect(s.size, 1);
  });

  test('default clock stamps the current time', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SaveStore.open();
    await store.write('now', 'x');
    final at = DateTime.parse(store.list().single.savedAt);
    expect(DateTime.now().difference(at).inMinutes.abs(), lessThan(5));
  });
}
