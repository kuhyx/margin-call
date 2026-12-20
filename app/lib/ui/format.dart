/// Number formatting for the UI (port of packages/gui/src/format.ts).
library;

import 'package:margin_call/engine/core/util.dart';

/// `$1.23M`, `-$4.5K`, `$12.00`.
String money(double n) => '${n < 0 ? '-' : ''}\$${big(n.abs())}';

/// `1.23B`, `-4.5K`, `12.00`: an amount in no particular currency.
String big(double n) {
  final a = n.abs();
  final s = a >= 1e9
      ? '${jsFixed(a / 1e9, 2)}B'
      : a >= 1e6
      ? '${jsFixed(a / 1e6, 2)}M'
      : a >= 1e4
      ? '${jsFixed(a / 1e3, 1)}K'
      : jsFixed(a, 2);
  return '${n < 0 ? '-' : ''}$s';
}

/// A price with more decimals the smaller it is.
String px(double n) => n.abs() >= 100
    ? jsFixed(n, 2)
    : n.abs() >= 1
    ? jsFixed(n, 3)
    : jsFixed(n, 4);

/// `0.0123` -> `1.23%`.
String pct(double n, [int d = 2]) => '${jsFixed(n * 100, d)}%';

/// A quantity with thousands separators and up to 2 decimals.
String qty(double n) {
  final neg = n < 0;
  var s = jsFixed(n.abs(), 2);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  final dot = s.indexOf('.');
  final whole = dot < 0 ? s : s.substring(0, dot);
  final frac = dot < 0 ? '' : s.substring(dot);
  final buf = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buf.write(',');
    buf.write(whole[i]);
  }
  return '${neg && s != '0' ? '-' : ''}$buf$frac';
}

/// +1 / -1 / 0 for colouring a value up/down.
int sign(double n) => n > 0
    ? 1
    : n < 0
    ? -1
    : 0;
