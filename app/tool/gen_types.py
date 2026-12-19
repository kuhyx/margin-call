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


# TODO(session 10): map tsType -> Dart type + fromJson/toJson expressions, emit classes,
# subclass the union members (InstrumentBase/AgentBase) from hand-written bases.
if __name__ == '__main__':
    defs = {}
    for f in sorted(SRC.glob('*.ts')):
        defs.update(parse(f.read_text()))
    for k, (ext, fs) in defs.items():
        print(k, ext, len(fs))
