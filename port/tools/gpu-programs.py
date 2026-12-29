#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""gpu-programs.py REPORT [LATER_REPORT]: who used the GPU, the busiest first.

A report is what `sysctl -n debug.baldur_gpu_programs` says in macOS; lab.sh saves one with each of its rounds (logs/labN/*-gpu-programs.txt).
One report: since the start. Two of the same start: between them."""
import re
import sys
from pathlib import Path


def read(text):
    at = re.search(r'^at (\d+) ms', text, re.M)
    if not at:
        raise SystemExit('not a report of debug.baldur_gpu_programs')
    rows = {}
    for pid, ms, jobs, slow, longest, name in re.findall(r'^(-?\d+) (\d+) (\d+) (\d+) (\d+) (.*)$', text, re.M):
        rows[int(pid), name] = [int(ms), int(jobs), int(slow), int(longest)]
    return int(at.group(1)), rows


def between(first, later):
    """Counters only grow; a program that was among "all others" in one of the two shows up with what is known."""
    if later[0] < first[0]:
        raise SystemExit('the second report is older, or from another start')
    rows = {}
    for key, new in later[1].items():
        old = first[1].get(key, [0, 0, 0, 0])
        rows[key] = [max(new[i] - old[i], 0) for i in range(3)] + [new[3]]
    return later[0] - first[0], rows


def table(span, rows):
    lines = [f'{span / 1000:.0f} s, GPU busy {100 * sum(r[0] for r in rows.values()) / max(span, 1):.0f}%',
             f'{"of the span":>11} {"jobs":>8} {"over 16 ms":>10} {"longest":>8}  program']
    for (pid, name), (ms, jobs, slow, longest) in sorted(rows.items(), key=lambda r: -r[1][0]):
        if jobs:
            lines.append(f'{100 * ms / max(span, 1):10.1f}% {jobs:8} {slow:10} {longest:5} ms  {name}' + (f' ({pid})' if pid > 0 else ''))
    return '\n'.join(lines)


if __name__ == '__main__':
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    reports = [read(Path(p).read_text(errors='replace')) for p in sys.argv[1:]]
    print(table(*(reports[0] if len(reports) == 1 else between(*reports))))
