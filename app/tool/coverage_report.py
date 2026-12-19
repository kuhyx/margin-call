#!/usr/bin/env python3
"""Print line coverage from an lcov file.

Usage: coverage_report.py [lcov.info] [path-substring ...]
With substrings, only files whose path contains one of them are listed, and
the missed line numbers are printed. Exits 1 if any listed line is missed.
"""
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "coverage/lcov.info"
filters = sys.argv[2:]
cur = None
tot, miss = {}, {}
for line in open(path):
    line = line.strip()
    if line.startswith("SF:"):
        cur = line[3:].split("lib/", 1)[-1]
        tot.setdefault(cur, 0)
        miss.setdefault(cur, [])
    elif line.startswith("DA:"):
        n, h = map(int, line[3:].split(",")[:2])
        tot[cur] += 1
        if h == 0:
            miss[cur].append(n)
files = [f for f in tot if not filters or any(s in f for s in filters)]
T = sum(tot[f] for f in files)
M = sum(len(miss[f]) for f in files)
print(f"total {T} lines, {M} missed, {100 * (T - M) / max(T, 1):.2f}%")
for f in sorted(files, key=lambda f: -len(miss[f])):
    if miss[f]:
        print(f"{len(miss[f])}/{tot[f]} {f}: {','.join(map(str, miss[f]))}"
              if filters else f"{len(miss[f])}/{tot[f]} {f}")
sys.exit(1 if M else 0)
