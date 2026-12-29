#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""watts.py LOG...: what the tablet took, minute by minute, and with which settings (tools/pull-log.sh: logs/m3-logN/*/msgbuf.txt).

A minute counts as moving when pictures came in at least 60 % of the looks, as still below 10 %. Compare runs only when the same things were done:
the watts follow what moves on the screen far more than any one setting. The first two minutes after the start are left out of the averages."""
import re
import sys
from pathlib import Path

LINE = re.compile(r'\[ *(\d+\.\d+)\]: ')


def minutes(text):
    """One row for each "BALDUR Load:" line, with the last known clock, brightness and settings. Lines of other programs run into ours: no ^ anywhere."""
    known = {'mhz': None, 'memory': None, 'gpu_floors': 0, 'hz': 165, 'wifi': 'awake', 'nits': None}
    rows, at = [], 0.0
    pieces = LINE.split(text)
    for stamp, line in zip(pieces[1::2], pieces[2::2]):
        at = float(stamp)
        if m := re.search(r'\[iceland-gpu\] live .*?since the last line (\d+) MHz on average.*?floors (\d+)', line, re.S):
            known.update(mhz=int(m[1]), gpu_floors=int(m[2]))
            asked = re.search(r'memory asked for (\d+) MB/s', line)
            known['memory'] = int(asked[1]) / 1000 if asked else None
        if m := re.search(r'BALDUR Panel: (\d+) Hz, now', line):
            known['hz'] = int(m[1])
        if m := re.search(r'macOS sets timing \d+: done, frame clock (\d+) Hz', line):
            known['hz'] = int(m[1])
        if m := re.search(r'vdev \d+ power save (on|off)', line):
            known['wifi'] = 'sleeps' if m[1] == 'on' else 'awake'
        if m := re.search(r'BALDUR Backlight: request \d+: (\d+)/65536 nits', line):
            known['nits'] = int(m[1]) // 65536
        m = re.search(r'BALDUR Load: \d+ s .*?levels ([\d.]+)/27 and ([\d.]+)/26.*?busiest core (\d+) and (\d+) per mille.*?the tablet takes (\d+) mW'
                      r'.*?floors (\d+), a finger in (\d+)% of the looks, pictures in (\d+)%', line, re.S)
        if m:
            rows.append(dict(known, at=at, levels=(float(m[1]), float(m[2])), core=max(int(m[3]), int(m[4])) // 10, mw=int(m[5]), cpu_floors=int(m[6]),
                             pictures=int(m[8])))
    return rows


def settings(row):
    return f"cpu floors {row['cpu_floors']}, gpu floors {row['gpu_floors']}, {row['hz']} Hz, Wi-Fi {row['wifi']}"


def averages(rows):
    groups = {}
    for row in rows:
        kind = 'moving' if row['pictures'] >= 60 else 'still' if row['pictures'] < 10 else None
        if kind and row['at'] > 120:
            groups.setdefault((kind, settings(row)), []).append(row['mw'])
    return {key: (sum(v) / len(v) / 1000, min(v) / 1000, max(v) / 1000, len(v)) for key, v in sorted(groups.items())}


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    everything = []
    for path in sys.argv[1:]:
        rows = minutes(Path(path).read_text(errors='replace'))
        everything += rows
        print(f'{path}\n{"second":>7} {"watts":>6} {"pictures":>9} {"GPU MHz":>8} {"GB/s":>5} {"clock levels":>13} {"busiest core":>13} {"nits":>5}  settings')
        for r in rows:
            print(f"{r['at']:7.0f} {r['mw'] / 1000:6.1f} {r['pictures']:8}% {r['mhz'] or '?':>8} {r['memory'] or '?':>5} {r['levels'][0]:6.1f} {r['levels'][1]:6.1f} {r['core']:12}% "
                  f"{'?' if r['nits'] is None else r['nits']:>5}  {settings(r)}")
    print('\naverage (from, to, minutes)')
    for (kind, what), (mean, low, high, count) in averages(everything).items():
        print(f'{kind:>7} {mean:5.1f} W ({low:.1f} to {high:.1f}, {count})  {what}')
