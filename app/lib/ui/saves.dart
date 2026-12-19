/// Save slots in shared_preferences (port of packages/gui/src/saves.ts).
library;

import 'package:margin_call/engine/core/util.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefix = 'margin-call:save:';

class SaveSlot {
  const SaveSlot(this.slot, this.savedAt, this.size);
  final String slot;

  /// ISO-8601 time of the save.
  final String savedAt;

  /// Length of the save string in characters.
  final int size;
}

class SaveStore {
  SaveStore(this._prefs, [DateTime Function()? now])
    : _now = now ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static Future<SaveStore> open() async =>
      SaveStore(await SharedPreferences.getInstance());

  /// Newest first.
  List<SaveSlot> list() {
    final out = <SaveSlot>[];
    for (final k in _prefs.getKeys()) {
      if (!k.startsWith(_prefix) || k.endsWith(':meta')) continue;
      out.add(
        SaveSlot(
          k.substring(_prefix.length),
          _prefs.getString('$k:meta') ?? '',
          _prefs.getString(k)?.length ?? 0,
        ),
      );
    }
    return stableSort(out, (a, b) => b.savedAt.compareTo(a.savedAt));
  }

  Future<void> write(String slot, String data) async {
    await _prefs.setString('$_prefix$slot', data);
    await _prefs.setString(
      '$_prefix$slot:meta',
      _now().toUtc().toIso8601String(),
    );
  }

  String? read(String slot) => _prefs.getString('$_prefix$slot');

  Future<void> remove(String slot) async {
    await _prefs.remove('$_prefix$slot');
    await _prefs.remove('$_prefix$slot:meta');
  }
}
