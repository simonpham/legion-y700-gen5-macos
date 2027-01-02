#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""The list of the places where the macOS file lies on the flash: what the kernel's table is made of, and what must never become one.   tests/pinned_extents.py
A wrong table makes the storage driver write into files of Android, so every list that is not exactly one file without holes is refused."""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / 'tools/pinned-extents-header.py'
MIB = 1 << 20
bad = 0


def need(ok, what):
    global bad
    print(('ok    ' if ok else 'WRONG ') + what)
    bad += not ok


def run(text, before=None):
    with tempfile.TemporaryDirectory() as folder:
        source, target = Path(folder) / 'extents.txt', Path(folder) / 'table.h'
        source.write_text(text)
        if before is not None:
            target.write_text(before)
        seen = target.stat().st_mtime_ns if before is not None else 0
        done = subprocess.run([sys.executable, '-I', str(TOOL), str(source), str(target)], capture_output=True, text=True)
        return done.returncode, target.read_text() if target.exists() else None, target.exists() and target.stat().st_mtime_ns == seen


def listed(pieces, total=None):
    at, lines = 0, []
    for place, size in pieces:
        lines.append(f'{at} {place} {size} 0x00001088')
        at += size
    return '\n'.join(lines + ([f'total {total}'] if total is not None else [])) + '\n'


good = [(700 * MIB, 128 * MIB), (100 * MIB, 64 * MIB), (900 * MIB, 2 * MIB)]
code, text, _ = run(listed(good, 194 * MIB))
rows = [tuple(map(int, r)) for r in re.findall(r'\{ (\d+)U, (\d+)U, (\d+)U \}', text or '')]
need(code == 0 and rows == [(0, 179200, 32768), (32768, 25600, 16384), (49152, 230400, 512)], 'three pieces in the order of the file')
need('kPinnedFileBlocks = 49664U' in text and 'kPinnedExtentCount = 3U' in text, 'their number and the size of the file')
need(run(listed(good), text)[2], 'a table that is right already is left alone')
need(run(listed(good[:2]), text)[1] != text, 'another file gets another table')
many = [(i * 4 * MIB, 2 * MIB) for i in range(5000)]
code, text, _ = run(listed(many))
need(code == 0 and 'kPinnedExtentCount = 5000U' in text, 'a file in 5000 pieces')
for what, lines in {
    'nothing at all': '',
    'an error message instead of a list': 'open file: errno 2\n',
    'a hole': f'0 0 {MIB} 0x0\n{2 * MIB} {8 * MIB} {MIB} 0x0\n',
    'two pieces for one part of the file': f'0 0 {2 * MIB} 0x0\n{MIB} {8 * MIB} {MIB} 0x0\n',
    'the end missing (another total)': listed(good[:2], 194 * MIB),
    'two pieces in one place of the flash': listed([(64 * MIB, 8 * MIB), (68 * MIB, 8 * MIB)]),
    'an odd place': f'0 {MIB + 512} {MIB} 0x0\n',
    'an empty piece': f'0 {MIB} 0 0x0\n',
}.items():
    code, text, _ = run(lines)
    need(code != 0 and text is None, 'refused: ' + what)
sys.exit(bad != 0)
