/// Deterministic, serializable PRNG (sfc32), bit-identical to the TypeScript
/// engine's `core/rng.ts`. All arithmetic is masked to 32 bits and the 32-bit
/// multiply is split into 16-bit halves, so results match on the VM and on web.
library;

import 'dart:math' as math;

import 'package:margin_call/engine/core/fdmath.dart';

const int _mask = 0xFFFFFFFF;

/// 32-bit wrapping multiply (like JS `Math.imul`, but unsigned).
int imul32(int a, int b) {
  final aHi = (a >>> 16) & 0xFFFF;
  final aLo = a & 0xFFFF;
  final bHi = (b >>> 16) & 0xFFFF;
  final bLo = b & 0xFFFF;
  return (aLo * bLo + (((aHi * bLo + aLo * bHi) << 16) & _mask)) & _mask;
}

class RngState {
  RngState(this.a, this.b, this.c, this.d);

  factory RngState.fromJson(Map<String, dynamic> j) =>
      RngState(j['a'] as int, j['b'] as int, j['c'] as int, j['d'] as int);

  int a;
  int b;
  int c;
  int d;

  Map<String, int> toJson() => {'a': a, 'b': b, 'c': c, 'd': d};
}

RngState seedRng(int seed) {
  var s = seed & _mask;
  int next() {
    s = (s + 0x9e3779b9) & _mask;
    var z = s;
    z = imul32(z ^ (z >>> 16), 0x85ebca6b);
    z = imul32(z ^ (z >>> 13), 0xc2b2ae35);
    return (z ^ (z >>> 16)) & _mask;
  }

  final st = RngState(next(), next(), next(), next());
  for (var i = 0; i < 12; i++) {
    nextUint32(st);
  }
  return st;
}

int nextUint32(RngState st) {
  final t = (((st.a + st.b) & _mask) + st.d) & _mask;
  st
    ..d = (st.d + 1) & _mask
    // JS `^` yields a signed int32, and the state stores it as such.
    ..a = (st.b ^ (st.b >>> 9)).toSigned(32)
    ..b = (st.c + ((st.c << 3) & _mask)) & _mask
    ..c = (((st.c << 21) & _mask) | (st.c >>> 11)) & _mask
    ..c = (st.c + t) & _mask;
  return t;
}

/// Uniform in [0, 1).
double rand(RngState st) => nextUint32(st) / 4294967296;

double randRange(RngState st, double lo, double hi) =>
    lo + (hi - lo) * rand(st);

int randInt(RngState st, int lo, int hiInclusive) =>
    lo + (rand(st) * (hiInclusive - lo + 1)).floor();

/// Standard normal via Box-Muller (consumes two uniforms).
double randNormal(RngState st) {
  final u = math.max(rand(st), 1e-12);
  final v = rand(st);
  return math.sqrt(-2 * fdLog(u)) * fdCos(2 * math.pi * v);
}

List<T> shuffleInPlace<T>(RngState st, List<T> arr) {
  for (var i = arr.length - 1; i > 0; i--) {
    final j = (rand(st) * (i + 1)).floor();
    final tmp = arr[i];
    arr[i] = arr[j];
    arr[j] = tmp;
  }
  return arr;
}
