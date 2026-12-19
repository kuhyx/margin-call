// Plays every scenario to the end (exercising the exchange, agents and pricing
// for real) and checks the final world hash against the TypeScript trace.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/math.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';
import 'package:margin_call/engine/scenarios/registry.dart';
import 'package:margin_call/engine/sim/engine.dart';

String canonical(Object? json) => jsJson(json, sortKeys: true);

void main() {
  for (final def in scenarios) {
    test('${def.id}: final state hash matches TS and JSON round-trips', () {
      final lines = File('test/fixtures/${def.id}.jsonl')
          .readAsLinesSync()
          .where((l) => l.isNotEmpty)
          .toList();
      final w = def.build();
      for (var i = 1; i < lines.length; i++) {
        step(w);
      }
      final last = jsonDecode(lines.last) as List<dynamic>;
      expect(w.tick, last[0]);
      final state = canonical(w.toJson());
      expect(fnv1a(state), last[1]);
      final copy = WorldState.fromJson(
        jsonDecode(jsJson(w.toJson())) as Map<String, dynamic>,
      );
      expect(canonical(copy.toJson()), state);
    });
  }
}
