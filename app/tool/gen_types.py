#!/usr/bin/env python3
"""Generate lib/engine/core/types.dart from the TypeScript engine's state types.

Plain interfaces become mutable Dart classes with fromJson/toJson. String-literal
unions stay `String` (the engine compares them like the TS code does). Unions of
interfaces (Instrument, AgentState, TimelineAction) and inline object types are
listed in HAND and written by hand in types_union.dart.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'packages/engine/src/core/types'
OUT = ROOT / 'app/lib/engine/core/types.dart'

INT_FIELDS = {'tick', 'seq', 'schemaVersion', 'seed', 'startYear', 'levels', 'covenantBreaches', 'maxEvents',
              'maxCandles', 'maxRecentFills', 'borrowFeeDivisor', 'closeBeforeExpiry', 'withdrawBeforeExpiry',
              'marginCalls', 'forcedLiquidations', 'pegSnaps', 'cdsPayouts', 'bankruptcies', 'bankRuns',
              'negativePriceTrades', 'deliveryPenalties', 'ratingDowngrades', 'lastTradeTick'}


def is_int(name: str) -> bool:
    return name in INT_FIELDS or name.endswith('Tick') or name.endswith('Ticks')


def parse(text: str) -> dict[str, tuple[str | None, list[tuple[str, str, bool]]]]:
    """interface name -> (extends, [(field, tsType, optional)])"""
    out = {}
    for m in re.finditer(r'export interface (\w+)(?: extends (\w+))? \{(.*?)\n\}', text, re.S):
        fields = []
        body = re.sub(r'/\*\*.*?\*/|//[^\n]*', '', m.group(3), flags=re.S)
        for fm in re.finditer(r'^\s*(\w+)(\?)?: (.+?);\s*$', body, re.M):
            fields.append((fm.group(1), fm.group(3).strip(), bool(fm.group(2))))
        out[m.group(1)] = (m.group(2), fields)
    return out


def dart_type(name: str, ts: str) -> str:
    """Dart type for a TS field type (inline object types -> 'Map<String, dynamic>' for hand-fixing)."""
    nullable = ts.endswith(' | null')
    base = ts[:-7] if nullable else ts
    if base in ('number',):
        t = 'int' if is_int(name) else 'double'
    elif base in ('string', 'Id') or re.fullmatch(r"('[^']*'\s*\|?\s*)+", base) or base in (
            'Side', 'Jurisdiction', 'CurrencyRegime', 'CreditRating', 'OrderType', 'OrderTag', 'PolicyMode',
            'InstrumentKind', 'Seniority', 'OptionType', 'EntityKind', 'CompanyKind', 'LoanKind', 'SwapKind',
            'AgentKind', 'ValuationModel', 'SimEventType'):
        t = 'String'
    elif base == 'boolean' or base == 'false':
        t = 'bool'
    elif m := re.fullmatch(r'Record<(?:Id|string), (\w+)(\[\])?>', base):
        inner = dart_type(name, m.group(1) + ('[]' if m.group(2) else ''))
        t = f'Map<String, {inner}>'
    elif m := re.fullmatch(r'(\w+)\[\]', base):
        t = f'List<{dart_type(name, m.group(1))}>'
    elif base == '[number, number]':
        t = 'List<double>'
    elif re.fullmatch(r'\w+', base):
        t = base
    else:
        t = 'Map<String, dynamic>'  # inline object / mixed record: hand-written
    return t + ('?' if nullable else '')


def from_json(t: str, e: str) -> str:
    if t.endswith('?'):
        return f'{e} == null ? null : {from_json(t[:-1], e)}'
    if t == 'double':
        return f'({e}! as num).toDouble()'
    if t == 'int':
        return f'({e}! as num).toInt()'
    if t in ('String', 'bool'):
        return f'{e}! as {t}'
    if t == 'Map<String, dynamic>':
        return f'Map<String, dynamic>.of({e}! as Map<String, dynamic>)'
    if m := re.fullmatch(r'Map<String, (.+)>', t):
        return f'({e}! as Map<String, dynamic>).map((k, v) => MapEntry(k, {from_json(m.group(1), "v")}))'
    if m := re.fullmatch(r'List<(.+)>', t):
        return f'[for (final v in {e}! as List<dynamic>) {from_json(m.group(1), "v")}]'
    return f'{t}.fromJson({e}! as Map<String, dynamic>)'


def to_json(t: str, e: str) -> str:
    if t.endswith('?'):
        inner = to_json(t[:-1], e + '!')
        return e if inner == e + '!' else f'{e} == null ? null : {inner}'
    if t in ('double', 'int', 'String', 'bool', 'Map<String, dynamic>'):
        return e
    if m := re.fullmatch(r'Map<String, (.+)>', t):
        inner = to_json(m.group(1), 'v')
        return e if inner == 'v' else f'{e}.map((k, v) => MapEntry(k, {inner}))'
    if m := re.fullmatch(r'List<(.+)>', t):
        inner = to_json(m.group(1), 'v')
        return e if inner == 'v' else f'[for (final v in {e}) {inner}]'
    return f'{e}.toJson()'


def emit_class(name: str, fields: list[tuple[str, str, bool]]) -> str:
    fs = [(f, dart_type(f, ts) + ('?' if opt and not dart_type(f, ts).endswith('?') else '')) for f, ts, opt in fields]
    out = [f'class {name} {{', f'  {name}({{']
    out += [f'    {"" if t.endswith("?") else "required "}this.{f},' for f, t in fs]
    out += ['  });', '', f'  factory {name}.fromJson(Map<String, dynamic> j) => {name}(']
    out += ['    ' + f + ': ' + from_json(t, "j['" + f + "']") + ',' for f, t in fs]
    out += ['  );', '']
    out += [f'  {t} {f};' for f, t in fs]
    out += ['', '  Map<String, Object?> toJson() => {']
    out += [f"    '{f}': {to_json(t, f)}," for f, t in fs]
    out += ['  };', '}', '']
    return '\n'.join(out)


# TODO(session 10): map tsType -> Dart type + fromJson/toJson expressions, emit classes,
# subclass the union members (InstrumentBase/AgentBase) from hand-written bases.
HAND = {'InstrumentBase', 'AgentBase'}


LIMIT = 13000  # repo rule: every file <= 15000 bytes
HEADER = ['// GENERATED by tool/gen_types.py from packages/engine/src/core/types/*.ts.',
          '// Do not edit by hand; rerun the generator.', '// ignore_for_file: type=lint', '']


def main() -> None:
    parts_dir = OUT.parent / 'types'
    parts_dir.mkdir(exist_ok=True)
    for old in parts_dir.glob('gen_*.dart'):
        old.unlink()
    names = []
    for f in sorted(SRC.glob('*.ts')):
        defs = parse(f.read_text())
        chunks, cur = [], ''
        for k, (ext, fs) in defs.items():
            if ext is not None or k in HAND:
                continue
            c = emit_class(k, fs)
            if cur and len(cur) + len(c) > LIMIT:
                chunks.append(cur)
                cur = ''
            cur += c + '\n'
        if cur:
            chunks.append(cur)
        for n, body in enumerate(chunks, 1):
            name = f'gen_{f.stem}_{n}.dart'
            imports = ["import 'package:margin_call/engine/core/types.dart';", '']
            (parts_dir / name).write_text('\n'.join(HEADER + imports) + body)
            names.append(name)
    barrel = HEADER[:2] + ['library;', '', "export 'package:margin_call/engine/core/rng.dart' show RngState;",
                           "export 'package:margin_call/engine/core/types_union.dart';"]
    barrel += [f"export 'package:margin_call/engine/core/types/{n}';" for n in names]
    OUT.write_text('\n'.join(barrel) + '\n')
    print(f'wrote {OUT} + {len(names)} parts: {names}')


if __name__ == '__main__':
    main()
