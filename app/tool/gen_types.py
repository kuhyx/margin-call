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


INLINE = {'ratingHistory': 'RatingChange', 'convertible': 'ConvertibleTerms', 'basket': 'BasketLeg',
          'etfArb': 'EtfArbTarget', 'cdsStrategy': 'CdsStrategyLeg', 'callBuying': 'CallBuyingPlan'}
# sealed union bases: TS base interface -> (Dart class, discriminator field)
BASES = {'InstrumentBase': ('Instrument', 'kind'), 'AgentBase': ('AgentState', 'kind'),
         'TimelineAction': ('TimelineAction', 'type')}


def fields_of(body: str) -> list[tuple[str, str, bool]]:
    body = re.sub(r'/\*\*.*?\*/|//[^\n]*', '', body, flags=re.S)
    return [(fm.group(1), fm.group(3).strip(), bool(fm.group(2)))
            for fm in re.finditer(r'(\w+)(\?)?: ([^;{}]+?)\s*(?:;|$)', body.strip(), re.M)]


def parse(text: str) -> dict[str, tuple[str | None, list[tuple[str, str, bool]]]]:
    """interface name -> (extends, [(field, tsType, optional)]), in source order"""
    out: dict[str, tuple[str | None, list[tuple[str, str, bool]]]] = {}
    for m in re.finditer(r'export interface (\w+)(?: extends (\w+))? \{(.*?)\n\}', text, re.S):
        body = m.group(3)
        for im in list(re.finditer(r'^\s*(\w+): (Array<)?\{(.*?)\}(>)?( \| null)?;', body, re.M)):
            name = INLINE[im.group(1)]
            out[name] = (None, fields_of(im.group(3)))
            ts = name + ('[]' if im.group(2) else '') + (' | null' if im.group(5) else '')
            body = body.replace(im.group(0), f'  {im.group(1)}: {ts};')
        out[m.group(1)] = (m.group(2), fields_of(body))
    if um := re.search(r'export type TimelineAction =(.*?);\n', text, re.S):
        out['TimelineAction'] = (None, [('type', 'string', False)])
        for am in re.finditer(r'\{(.*?)\}', um.group(1)):
            fs = fields_of(am.group(1))
            lit = fs[0][1].strip("'")
            out[''.join(w.capitalize() for w in lit.split('_')) + 'Action'] = ('TimelineAction', fs)
    return out


def dart_type(name: str, ts: str) -> str:
    """Dart type for a TS field type."""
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
    elif base == 'Record<string, number | string | boolean | null>':
        t = 'Map<String, Object?>'
    elif base == '[number, number]':
        t = 'List<double>'
    elif re.fullmatch(r'\w+', base):
        t = base
    else:
        raise ValueError(f'unmapped TS type {name}: {ts}')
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
    if t == 'Map<String, Object?>':
        return f'Map<String, Object?>.of({e}! as Map<String, dynamic>)'
    if m := re.fullmatch(r'Map<String, (.+)>', t):
        return f'({e}! as Map<String, dynamic>).map((k, v) => MapEntry(k, {from_json(m.group(1), "v")}))'
    if m := re.fullmatch(r'List<(.+)>', t):
        return f'[for (final v in {e}! as List<dynamic>) {from_json(m.group(1), "v")}]'
    return f'{t}.fromJson({e}! as Map<String, dynamic>)'


def to_json(t: str, e: str) -> str:
    if t.endswith('?'):
        inner = to_json(t[:-1], e + '!')
        return e if inner == e + '!' else f'{e} == null ? null : {inner}'
    if t in ('double', 'int', 'String', 'bool', 'Map<String, Object?>'):
        return e
    if m := re.fullmatch(r'Map<String, (.+)>', t):
        inner = to_json(m.group(1), 'v')
        return e if inner == 'v' else f'{e}.map((k, v) => MapEntry(k, {inner}))'
    if m := re.fullmatch(r'List<(.+)>', t):
        inner = to_json(m.group(1), 'v')
        return e if inner == 'v' else f'[for (final v in {e}) {inner}]'
    return f'{e}.toJson()'


def dart_fields(fields: list[tuple[str, str, bool]]) -> list[tuple[str, str]]:
    out = []
    for f, ts, opt in fields:
        t = dart_type(f, ts)
        out.append((f, t + ('?' if opt and not t.endswith('?') else '')))
    return out


def json_entry(f: str, t: str, optional: set[str]) -> str:
    v = to_json(t, f)
    return f"    if ({f} != null) '{f}': {v.replace(f + ' == null ? null : ', '')}," if f in optional else f"    '{f}': {v},"


def ctor_param(prefix: str, f: str, t: str) -> str:
    return f'    {"" if t.endswith("?") else "required "}{prefix}.{f},'


def emit_class(name: str, fields: list[tuple[str, str, bool]]) -> str:
    opt = {f for f, _, o in fields if o}
    fs = dart_fields(fields)
    out = [f'class {name} {{', f'  {name}({{']
    out += [ctor_param('this', f, t) for f, t in fs]
    out += ['  });', '', f'  factory {name}.fromJson(Map<String, dynamic> j) => {name}(']
    out += ['    ' + f + ': ' + from_json(t, "j['" + f + "']") + ',' for f, t in fs]
    out += ['  );', '']
    out += [f'  {t} {f};' for f, t in fs]
    out += ['', '  Map<String, Object?> toJson() => {']
    out += [json_entry(f, t, opt) for f, t in fs]
    out += ['  };', '}', '']
    return '\n'.join(out)


def emit_base(name: str, disc: str, fields: list[tuple[str, str, bool]], subs: list[tuple[str, str]]) -> str:
    opt = {f for f, _, o in fields if o}
    fs = [(f, t) for f, t in dart_fields(fields) if f != disc]
    out = [f'sealed class {name} {{', f'  {name}({{' if fs else f'  {name}();']
    if fs:
        out += [ctor_param('this', f, t) for f, t in fs] + ['  });']
    out += ['', f'  factory {name}.fromJson(Map<String, dynamic> j) =>', f"      switch (j['{disc}']) {{"]
    out += [f"        '{lit}' => {sub}.fromJson(j)," for sub, lit in subs]
    out += [f"        final Object? other => throw ArgumentError.value(other, '{disc}'),", '      };', '']
    out += [f'  String get {disc};'] + [f'  {t} {f};' for f, t in fs]
    out += ['', '  Map<String, Object?> toJson() => {', f"    '{disc}': {disc},"]
    out += [json_entry(f, t, opt) for f, t in fs]
    out += ['  };', '}', '']
    return '\n'.join(out)


def emit_sub(name: str, base: str, disc: str, lit: str, base_fields, fields) -> str:
    opt = {f for f, _, o in base_fields + fields if o}
    bfs = [(f, t) for f, t in dart_fields(base_fields) if f != disc]
    fs = [(f, t) for f, t in dart_fields(fields) if f != disc]
    out = [f'class {name} extends {base} {{', f'  {name}({{' if bfs or fs else f'  {name}();']
    if bfs or fs:
        out += [ctor_param('super', f, t) for f, t in bfs] + [ctor_param('this', f, t) for f, t in fs] + ['  });']
    out += ['', f'  factory {name}.fromJson(Map<String, dynamic> j) => {name}(']
    out += ['    ' + f + ': ' + from_json(t, "j['" + f + "']") + ',' for f, t in bfs + fs]
    out += ['  );', '', '  @override', f"  String get {disc} => '{lit}';"]
    out += [f'  {t} {f};' for f, t in fs]
    if fs:
        out += ['', '  @override', '  Map<String, Object?> toJson() => {', '    ...super.toJson(),']
        out += [json_entry(f, t, opt) for f, t in fs]
        out += ['  };']
    out += ['}', '']
    return '\n'.join(out)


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
            if k in BASES:
                base, disc = BASES[k]
                subs = [(n, dict((a, b) for a, b, _ in sf)[disc].strip("'")) for n, (e, sf) in defs.items() if e == k]
                c = emit_base(base, disc, fs, subs)
            elif ext in BASES:
                base, disc = BASES[ext]
                lit = dict((a, b) for a, b, _ in fs)[disc].strip("'")
                c = emit_sub(k, base, disc, lit, defs[ext][1], fs)
            else:
                c = emit_class(k, fs)
            if cur and len(cur) + len(c) > LIMIT:
                chunks.append(cur)
                cur = ''
            cur += c + '\n'
        if cur:
            chunks.append(cur)
        for n, body in enumerate(chunks, 1):
            name = f'gen_{f.stem}_{n}.dart'
            (parts_dir / name).write_text('\n'.join(HEADER + ["part of '../types.dart';", '']) + body)
            names.append(name)
    barrel = HEADER[:2] + ['library;', '', "import 'package:margin_call/engine/core/rng.dart';", '',
                           "export 'package:margin_call/engine/core/rng.dart' show RngState;", '']
    barrel += [f"part 'types/{n}';" for n in names]
    OUT.write_text('\n'.join(barrel) + '\n')
    print(f'wrote {OUT} + {len(names)} parts: {names}')


if __name__ == '__main__':
    main()
