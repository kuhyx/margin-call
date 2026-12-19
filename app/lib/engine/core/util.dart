/// JavaScript-compatible helpers, so the Dart port behaves (and prints)
/// exactly like the TypeScript engine.
library;

import 'dart:convert';

/// Stable in-place sort (JS `Array.prototype.sort` is stable; Dart's
/// `List.sort` is not). Merge sort.
List<T> stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  if (list.length < 2) return list;
  final tmp = List<T>.of(list);
  void merge(int lo, int mid, int hi) {
    var i = lo;
    var j = mid;
    var k = lo;
    while (i < mid && j < hi) {
      tmp[k++] = compare(list[j], list[i]) < 0 ? list[j++] : list[i++];
    }
    while (i < mid) {
      tmp[k++] = list[i++];
    }
    while (j < hi) {
      tmp[k++] = list[j++];
    }
    for (var x = lo; x < hi; x++) {
      list[x] = tmp[x];
    }
  }

  for (var width = 1; width < list.length; width *= 2) {
    for (var lo = 0; lo < list.length - width; lo += 2 * width) {
      final hi = lo + 2 * width < list.length ? lo + 2 * width : list.length;
      merge(lo, lo + width, hi);
    }
  }
  return list;
}

/// Sign of a comparator result for doubles, like JS `a - b` in a sort
/// callback (NaN counts as equal).
int cmpNum(num a, num b) => a < b ? -1 : (a > b ? 1 : 0);

/// JavaScript `String(x)` for a number: integral values print without `.0`,
/// -0 prints as `0` (both languages print the shortest round-trip digits).
String jsStr(num x) {
  if (x is int) return x.toString();
  if (x == 0) return '0';
  final s = x.toString();
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

const String _punct = r'''_-,;:!?.'"()[]{}@*/\&#%`^+<=>|~$''';

/// ICU root collation rank of an ASCII character, as used by JavaScript
/// `localeCompare` (punctuation, then digits, then letters; case folded).
int _rank(int c) {
  final p = _punct.indexOf(String.fromCharCode(c));
  if (p >= 0) return 10 + p;
  if (c >= 0x30 && c <= 0x39) return 100 + c;
  if (c >= 0x61 && c <= 0x7a) return 200 + (c - 0x61);
  if (c >= 0x41 && c <= 0x5a) return 200 + (c - 0x41);
  return c <= 0x20 ? c : 1000 + c;
}

/// JavaScript `a.localeCompare(b)` for ASCII ids: compares case-insensitively
/// first, then lowercase before uppercase.
int jsLocaleCompare(String a, String b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final d = _rank(a.codeUnitAt(i)) - _rank(b.codeUnitAt(i));
    if (d != 0) return d.sign;
  }
  if (a.length != b.length) return (a.length - b.length).sign;
  for (var i = 0; i < n; i++) {
    final x = a.codeUnitAt(i);
    final y = b.codeUnitAt(i);
    if (x != y) return x > y ? -1 : 1;
  }
  return 0;
}

/// JavaScript `x.toFixed(digits)`.
String jsFixed(num x, int digits) => x.toDouble().toStringAsFixed(digits);

/// JavaScript `JSON.stringify` for plain JSON data (Maps keep insertion
/// order). With [sortKeys], object keys are sorted (canonical form used by
/// the determinism fixtures).
String jsJson(Object? v, {bool sortKeys = false}) {
  final b = StringBuffer();
  void enc(Object? v) {
    if (v == null || v is bool) {
      b.write('$v');
    } else if (v is num) {
      b.write(v.isFinite ? jsStr(v) : 'null');
    } else if (v is String) {
      b.write(jsonEncode(v));
    } else if (v is List<Object?>) {
      b.write('[');
      for (var i = 0; i < v.length; i++) {
        if (i > 0) b.write(',');
        enc(v[i]);
      }
      b.write(']');
    } else {
      final m = v as Map<String, Object?>;
      final keys = m.keys.toList();
      if (sortKeys) keys.sort();
      b.write('{');
      var first = true;
      for (final k in keys) {
        if (!first) b.write(',');
        first = false;
        b
          ..write(jsonEncode(k))
          ..write(':');
        enc(m[k]);
      }
      b.write('}');
    }
  }

  enc(v);
  return b.toString();
}
