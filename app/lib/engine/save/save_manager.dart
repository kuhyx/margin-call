/// Snapshot SaveManager. WorldState is plain JSON, so a save is the
/// serialized state plus a version and an FNV-1a checksum. Loading restores
/// the exact RNG stream, so a resumed game replays bit-identically.
/// The disk-backed FileStorage of the TS engine is not ported; the app
/// supplies its own [SaveStorage].
library;

import 'dart:convert';

import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/core/world.dart';

const int saveFormatVersion = 1;

class SaveFile {
  SaveFile({
    required this.format,
    required this.version,
    required this.scenarioId,
    required this.scenarioName,
    required this.tick,
    required this.savedAt,
    required this.label,
    required this.checksum,
    required this.state,
  });

  /// Always 'margin-call-save'.
  String format;
  int version;
  String scenarioId;
  String scenarioName;
  int tick;
  String savedAt;
  String label;
  String checksum;
  String state;

  Map<String, Object?> toJson() => {
    'format': format,
    'version': version,
    'scenarioId': scenarioId,
    'scenarioName': scenarioName,
    'tick': tick,
    'savedAt': savedAt,
    'label': label,
    'checksum': checksum,
    'state': state,
  };
}

class SaveSummary {
  SaveSummary({
    required this.slot,
    required this.label,
    required this.scenarioName,
    required this.tick,
    required this.savedAt,
  });

  String slot;
  String label;
  String scenarioName;
  int tick;
  String savedAt;
}

abstract class SaveStorage {
  void write(String slot, String data);
  String? read(String slot);
  List<String> list();
  void remove(String slot);
}

class MemoryStorage implements SaveStorage {
  final Map<String, String> _slots = {};

  @override
  void write(String slot, String data) {
    _slots[slot] = data;
  }

  @override
  String? read(String slot) => _slots[slot];

  /// Sorted like JS `Array.prototype.sort()` (UTF-16 code unit order).
  @override
  List<String> list() => _slots.keys.toList()..sort();

  @override
  void remove(String slot) {
    _slots.remove(slot);
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// JS `new Date().toISOString()` (millisecond precision, UTC).
String _isoNow() {
  final d = DateTime.now().toUtc();
  final ms = d.millisecond.toString().padLeft(3, '0');
  return '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-'
      '${_two(d.day)}T${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}.'
      '${ms}Z';
}

/// Serialize a world to a save string (pure; no storage).
String serializeWorld(WorldState w, [String label = '']) {
  final state = jsJson(w.toJson());
  final file = SaveFile(
    format: 'margin-call-save',
    version: saveFormatVersion,
    scenarioId: w.scenarioId,
    scenarioName: w.scenarioName,
    tick: w.tick,
    savedAt: _isoNow(),
    label: label,
    checksum: fnv1a(state),
    state: state,
  );
  return jsJson(file.toJson());
}

WorldState deserializeWorld(String data) {
  Object? file;
  try {
    file = jsonDecode(data);
  } on FormatException {
    throw EngineError('CORRUPT_SAVE', 'Save file is not valid JSON');
  }
  if (file is! Map<String, dynamic> || file['format'] != 'margin-call-save') {
    throw EngineError('BAD_FORMAT', 'Not a margin-call save');
  }
  final version = file['version'];
  if (version != saveFormatVersion) {
    final v = version is num ? jsStr(version) : '$version';
    throw EngineError('BAD_VERSION', 'Unsupported save version $v');
  }
  final state = file['state'];
  if (state is! String || fnv1a(state) != file['checksum']) {
    throw EngineError(
      'BAD_CHECKSUM',
      'Save checksum mismatch (file corrupted or edited)',
    );
  }
  return WorldState.fromJson(jsonDecode(state) as Map<String, dynamic>);
}

/// Hash of the full world state, used for determinism checks.
String worldHash(WorldState w) {
  return fnv1a(jsJson(w.toJson()));
}

class SaveManager {
  SaveManager([SaveStorage? storage]) : _storage = storage ?? MemoryStorage();

  final SaveStorage _storage;

  SaveSummary save(WorldState w, String slot, [String label = '']) {
    final data = serializeWorld(w, label);
    _storage.write(slot, data);
    return SaveSummary(
      slot: slot,
      label: label,
      scenarioName: w.scenarioName,
      tick: w.tick,
      savedAt: _isoNow(),
    );
  }

  WorldState load(String slot) {
    final data = _storage.read(slot);
    if (data == null) throw EngineError('NO_SAVE', 'No save in slot $slot');
    return deserializeWorld(data);
  }

  List<SaveSummary> list() {
    final out = <SaveSummary>[];
    for (final slot in _storage.list()) {
      final data = _storage.read(slot);
      if (data == null || data.isEmpty) continue;
      try {
        final f = jsonDecode(data) as Map<String, dynamic>;
        out.add(
          SaveSummary(
            slot: slot,
            label: f['label']! as String,
            scenarioName: f['scenarioName']! as String,
            tick: (f['tick']! as num).toInt(),
            savedAt: f['savedAt']! as String,
          ),
        );
      } on Object {
        /* skip unreadable */
      }
    }
    return out;
  }

  void remove(String slot) {
    _storage.remove(slot);
  }
}
