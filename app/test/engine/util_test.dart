import 'package:flutter_test/flutter_test.dart';
import 'package:margin_call/engine/core/util.dart';

void main() {
  test('jsLocaleCompare matches Node', () {
    const ids = [
      'ACC:PLAYER',
      'ACC:CB:US',
      'ACC-1',
      'ACC:a',
      'acc:A',
      'ACC_2',
      'ACC.3',
      'ACC:10',
      'ACC:9',
      'ACC9',
      'ACCa',
      'ACC:Z',
      'ACC:z',
      'EQ:BUS',
      'EQ:BUS:2',
      'EQ-BUS',
      'A',
      'a',
      'B',
      'b',
      'AB',
      'Ab',
      'aB',
      'ab',
      'A1',
      'A:1',
      'A-1',
      'A_1',
      'ACC:SYSTEM',
      'ACC:PUBLIC:EQ:GME',
      'ACC:ENT:X',
      'LN-5',
      'LN-50',
      'LN-6',
    ];
    // [...ids].sort((a, b) => a.localeCompare(b)) in Node 24.
    const node = [
      'a',
      'A',
      'A_1',
      'A-1',
      'A:1',
      'A1',
      'ab',
      'aB',
      'Ab',
      'AB',
      'ACC_2',
      'ACC-1',
      'ACC:10',
      'ACC:9',
      'acc:A',
      'ACC:a',
      'ACC:CB:US',
      'ACC:ENT:X',
      'ACC:PLAYER',
      'ACC:PUBLIC:EQ:GME',
      'ACC:SYSTEM',
      'ACC:z',
      'ACC:Z',
      'ACC.3',
      'ACC9',
      'ACCa',
      'b',
      'B',
      'EQ-BUS',
      'EQ:BUS',
      'EQ:BUS:2',
      'LN-5',
      'LN-50',
      'LN-6',
    ];
    expect(stableSort(List.of(ids), jsLocaleCompare), node);
    expect(jsLocaleCompare('x', 'x'), 0);
    expect(jsLocaleCompare(' ', '\u00e9') < 0, isTrue);
  });

  test('jsStr / jsFixed match Node', () {
    expect(
      [
        1e21,
        1.2345678901234568e20,
        -0.0,
        0.1 + 0.2,
        1e-7,
        123.5,
        -2.5,
        5e-324,
        1 / 3 * 1e6,
        7,
      ].map(jsStr),
      [
        '1e+21',
        '123456789012345680000',
        '0',
        '0.30000000000000004',
        '1e-7',
        '123.5',
        '-2.5',
        '5e-324',
        '333333.3333333333',
        '7',
      ],
    );
    expect(
      [
        (0.5, 0),
        (2.5, 0),
        (-2.5, 0),
        (1.005, 2),
        (1.45, 1),
        (123.456, 1),
        (-0.0001, 2),
        (1e-10, 4),
      ].map((p) => jsFixed(p.$1, p.$2)),
      ['1', '3', '-3', '1.00', '1.4', '123.5', '-0.00', '0.0000'],
    );
  });

  test('stableSort keeps equal elements in order', () {
    final xs = [for (var i = 0; i < 50; i++) (i % 3, i)];
    stableSort(xs, (a, b) => cmpNum(a.$1, b.$1));
    for (var i = 1; i < xs.length; i++) {
      final a = xs[i - 1];
      final b = xs[i];
      expect(a.$1 < b.$1 || (a.$1 == b.$1 && a.$2 < b.$2), isTrue);
    }
    expect(stableSort(<int>[], cmpNum), isEmpty);
    expect(cmpNum(2, 1), 1);
  });

  test('jsJson', () {
    final m = <String, Object?>{
      'b': 1.0,
      'a': [true, null, 'x"', 2.5],
      'c': double.nan,
    };
    expect(jsJson(m), '{"b":1,"a":[true,null,"x\\"",2.5],"c":null}');
    expect(
      jsJson(m, sortKeys: true),
      '{"a":[true,null,"x\\"",2.5],"b":1,"c":null}',
    );
  });
}
