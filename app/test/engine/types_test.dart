import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/types.dart';
import 'package:margin_call/engine/core/util.dart';

void main() {
  final fixtures = Directory('test/fixtures')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.jsonl'))
      .toList();

  test('fixtures exist', () => expect(fixtures, hasLength(5)));

  for (final f in fixtures) {
    test('WorldState JSON round-trips: ${f.path}', () {
      final line = f.readAsLinesSync().first;
      final raw = jsonDecode(line) as Map<String, dynamic>;
      final w = WorldState.fromJson(raw);
      final back = jsonDecode(jsJson(w.toJson())) as Map<String, dynamic>;
      expect(jsJson(back, sortKeys: true), jsJson(raw, sortKeys: true));
    });
  }
}
