#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""read-gpu-hang.py LOG [ADRENO_PM4_XML]: the GPU hangs in a kernel log (tools/pull-log.sh: logs/m3-logN/*/msgbuf.txt), their commands by name.

The driver writes them as "BALDUR GpuHang:" lines (package/adreno840/BaldurGpuHangReport.inc). ">>" marks the packet where the command processor stood.
It waits there or a little before: what the commands ahead of it started may be what does not end. The names are Mesa's (adreno_pm4.xml)."""
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parents[1]
log = Path(sys.argv[1]).read_text(errors='replace')
xml = Path(sys.argv[2]) if len(sys.argv) > 2 else here / 'work/nm213/mesa/src/freedreno/registers/adreno/adreno_pm4.xml'
names, events = {}, {}
if xml.is_file():
    part = None
    for line in xml.read_text().split('\n'):
        enum = re.search(r'<enum name="(\w+)"', line)
        if enum:
            part = {'adreno_pm4_type3_packets': names, 'vgt_event_type': events}.get(enum.group(1))
        value = re.search(r'<value name="(\w+)"\s+value="(\w+)"(.*)', line)
        if value and part is not None:
            old = re.search(r'variants="A[2-5]XX(?:-A[2-5]XX)?"', value.group(3))
            number = int(value.group(2), 0)
            if not old or number not in part:
                part[number] = value.group(1)


def odd(value):
    return bin(value).count('1') & 1 ^ 1


def packets(words, first):
    """(index, text, length) of each packet. The window may begin inside one: a header is only believed when its parity bits are right."""
    at = 0
    while at < len(words):
        w = words[at]
        kind, length, text = w >> 28, 1, None
        if kind == 7 and (w >> 15 & 1) == odd(w & 0x3fff) and (w >> 23 & 1) == odd(w >> 16 & 0x7f) and not w >> 24 & 0xf:
            code, length = w >> 16 & 0x7f, 1 + (w & 0x3fff)
            text = names.get(code, f'opcode 0x{code:02x}')
            if text.startswith('CP_EVENT_WRITE') and at + 1 < len(words):
                text += ' ' + events.get(words[at + 1] & 0xff, '?')
        elif kind == 4 and (w >> 7 & 1) == odd(w & 0x7f) and (w >> 27 & 1) == odd(w >> 8 & 0x3ffff):
            length = 1 + (w & 0x7f)
            text = f'registers 0x{w >> 8 & 0x3ffff:04x}+{w & 0x7f}'
        if text is None:
            yield first + at, f'{w:08x}', 1
        else:
            inside = words[at + 1:at + length]
            yield first + at, text + '  ' + ' '.join(f'{x:x}' for x in inside[:12]) + (' ...' if len(inside) > 12 else ''), length
        at += length


lists, stands = {}, {}
found = 0


def show():
    for name, rows in lists.items():
        words, first = [], min(rows)
        for at in sorted(rows):
            words += rows[at]
        place = stands.get(name, 0)
        print(f'-- {name}, the command processor at {place}')
        unknown = 0
        for at, text, length in packets(words, first):
            if length == 1 and re.fullmatch('[0-9a-f]{8}', text):
                unknown += 1
                continue
            if unknown:
                print(f'      ({unknown} words that begin no packet)')
                unknown = 0
            print(f'{">>" if at <= place < at + length else "  "} {at:5} {text}')
    lists.clear()
    stands.clear()


for line in re.split(r'\n|(?=BALDUR Gpu(?:Hang|Recover):)', log):
    if 'BALDUR GpuHang:' not in line and 'BALDUR GpuRecover: hang' not in line:
        continue
    text = line[line.index('BALDUR'):].strip()
    row = re.fullmatch(r'BALDUR GpuHang: (ib\d) \+(\d+):((?: [0-9a-f]{8})+)', text)
    if row:
        lists.setdefault(row.group(1), {})[int(row.group(2))] = [int(x, 16) for x in row.group(3).split()]
        continue
    place = re.search(r'GpuHang: (ib\d) 0x[0-9a-f]+ of \d+ words, stands at (\d+)', text)
    if place:
        stands[place.group(1)] = int(place.group(2))
    elif lists:
        show()
    found += 1
    print(text)
if lists:
    show()
if not found:
    print('no GPU hang in this log')
