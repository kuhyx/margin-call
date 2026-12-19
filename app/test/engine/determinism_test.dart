// Replays every scenario and compares the hash of the whole world after each
// tick with the TypeScript engine's trace (test/fixtures/<id>.jsonl, written by
// packages/engine/scripts/export-trace.ts). On a mismatch the Dart canonical
// state is written to /tmp/margin-call-<id>-<tick>.dart.json; diff it with
// `tsx scripts/export-trace.ts <id> <tick>`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/sim/engine.dart';

String canonical(Object? json) => jsJson(json, sortKeys: true);

/// First path where two decoded JSON values differ, or null.
String? firstDiff(Object? a, Object? b, [String path = r'$']) {
  if (a is Map && b is Map) {
    final keys = {...a.keys, ...b.keys}.toList()..sort();
    for (final k in keys) {
      final d = firstDiff(a[k], b[k], '$path.$k');
      if (d != null) return d;
    }
    return null;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return '$path: length ${a.length} vs ${b.length}';
    for (var i = 0; i < a.length; i++) {
      final d = firstDiff(a[i], b[i], '$path[$i]');
      if (d != null) return d;
    }
    return null;
  }
  return jsJson(a) == jsJson(b) ? null : '$path: ${jsJson(a)} vs ${jsJson(b)}';
}

void main() {
  for (final def in scenarios) {
    test('${def.id} matches the TypeScript trace tick by tick', () {
      final lines = File('test/fixtures/${def.id}.jsonl').readAsLinesSync();
      final w = def.build();
      final initial = jsonDecode(lines.first) as Map<String, dynamic>;
      final mine = jsonDecode(jsJson(w.toJson()));
      expect(firstDiff(mine, initial), isNull, reason: 'initial world');
      for (final line in lines.skip(1).where((l) => l.isNotEmpty)) {
        final rec = jsonDecode(line) as List<dynamic>;
        step(w);
        expect(w.tick, rec[0]);
        final state = canonical(w.toJson());
        if (fnv1a(state) != rec[1]) {
          final out = '/tmp/margin-call-${def.id}-${w.tick}.dart.json';
          File(out).writeAsStringSync('$state\n');
          fail('${def.id}: hash differs at tick ${w.tick}; state in $out');
        }
      }
      expect(w.tick, w.durationTicks);
    });
  }
}
