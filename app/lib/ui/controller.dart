/// Owns the world and the play loop (port of packages/gui/src/simController.ts).
library;

import 'dart:async';

import 'package:margin_call/engine/engine.dart';
import 'package:margin_call/ui/free_play.dart';
import 'package:margin_call/ui/snapshot.dart';
import 'package:material_ui/material_ui.dart';

/// Play speeds offered in the top bar: label -> ticks per second.
const speeds = <(String, int)>[('1×', 2), ('2×', 8), ('4×', 24), ('8×', 80)];

/// The speed after [tps] in [speeds] (wraps to the slowest).
int nextSpeed(int tps) {
  final i = speeds.indexWhere((s) => s.$2 == tps);
  return speeds[(i + 1) % speeds.length].$2;
}

/// The label of [tps] (e.g. `2×`), or `<tps>/s` for an unlisted speed.
String speedLabel(int tps) {
  for (final (label, t) in speeds) {
    if (t == tps) return label;
  }
  return '$tps/s';
}

class SimController extends ChangeNotifier {
  static const frame = Duration(milliseconds: 100);

  WorldState? _w;
  String? _selected;
  Snapshot? _snapshot;
  Timer? _timer;
  int _tps = 8;
  double _carry = 0;

  WorldState? get world => _w;
  Snapshot? get snapshot => _snapshot;
  bool get running => _timer != null;
  int get tps => _tps;

  /// Starts [scenarioId] (paused): a preset or `free-<country>`.
  void loadScenario(String scenarioId, [int? seed]) {
    final free = freePlayCountry(scenarioId);
    if (free != null) return _replace(buildFreePlay(free, seed));
    final def = getScenario(scenarioId);
    if (def == null) throw ArgumentError.value(scenarioId, 'scenarioId');
    _replace(def.build(seed));
  }

  /// Loads a save string; throws [EngineError] if it is not a valid save.
  void loadSave(String data) => _replace(deserializeWorld(data));

  void _replace(WorldState w) {
    pause();
    _w = w;
    _selected = null;
    _publish();
  }

  /// Serializes the current game.
  String save() => serializeWorld(_w!, _w!.scenarioName);

  void play() {
    final w = _w;
    if (running || w == null || w.tick >= w.durationTicks) return;
    _timer = Timer.periodic(frame, (_) {
      _carry += _tps * frame.inMilliseconds / 1000;
      final n = _carry.floor();
      _carry -= n;
      if (n > 0) advance(n);
    });
    notifyListeners();
  }

  void pause() {
    if (_timer == null) return;
    _timer!.cancel();
    _timer = null;
    notifyListeners();
  }

  void setSpeed(int ticksPerSecond) {
    _tps = ticksPerSecond.clamp(1, 240);
    notifyListeners();
  }

  /// Advances [n] ticks (stopping at the end of the scenario).
  void advance(int n) {
    final w = _w!;
    for (var i = 0; i < n && w.tick < w.durationTicks; i++) {
      step(w);
    }
    if (w.tick >= w.durationTicks) pause();
    _publish();
  }

  void select(String instrumentId) {
    _selected = instrumentId;
    _publish();
  }

  /// Runs a player command; returns the message to show.
  CommandResult run(Command c) {
    final r = dispatch(_w!, c);
    _publish();
    return r;
  }

  void _publish() {
    _snapshot = makeSnapshot(_w!, _selected);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
