import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/rng.dart';

// Reference values printed by the TypeScript engine (packages/engine/src/core/rng.ts), seed 1929.
void main() {
  test('matches the TypeScript sfc32 stream bit for bit', () {
    final st = seedRng(1929);
    expect(st.toJson(), {
      'a': -348974448 & 0xFFFFFFFF,
      'b': 1263972684,
      'c': 881716875,
      'd': 1990138045,
    });
    expect(
      [for (var i = 0; i < 5; i++) nextUint32(st)],
      [2905136281, 2601489845, 3258652183, 2125275624, 1979073724],
    );
    expect(rand(st), 0.6009161393158138);
    expect(randInt(st, 3, 9), 7);
    expect(randNormal(st), 0.2057354952126851);
    expect(shuffleInPlace(st, [0, 1, 2, 3, 4, 5, 6, 7]), [
      4,
      5,
      2,
      1,
      6,
      7,
      3,
      0,
    ]);
    expect(st.toJson(), {
      'a': 711408865,
      'b': 901906281,
      'c': 4205700624,
      'd': 1990138061,
    });
  });

  test('randRange, imul32 and JSON round trip', () {
    final st = seedRng(7);
    final copy = RngState.fromJson(st.toJson());
    final x = randRange(st, 10, 20);
    expect(x, inInclusiveRange(10, 20));
    expect(randRange(copy, 10, 20), x);
    expect(imul32(0xFFFFFFFF, 0xFFFFFFFF), 1);
    expect(
      imul32(0x12345678, 0x9abcdef0),
      (0x12345678 * 0x9abcdef0) & 0xFFFFFFFF,
    );
  });
}
