#!/usr/bin/env python3
"""tools/live/airdrop-trace.py FILE...: the numbers in a trace of AirDrop's radio (tools/live/airdrop-trace.sh)."""
import re
import sys


def middle(v, part=0.5):
    v = sorted(v)
    return v[min(len(v) - 1, int(len(v) * part))] if v else 0


for name in sys.argv[1:]:
    asked = there = None
    way, stay, waited, off, air, heard, gaps, sent, came, late = [], [], [], [], [], {}, [], {}, 0, 0
    first = last = heard_at = 0
    visits, where = {}, {}
    for line in open(name, encoding='utf-8', errors='replace'):
        m = re.search(r'awdl: t (\d+) (.*)', line)
        if not m:
            continue
        t, what = int(m[1]), m[2]
        first, last = first or t, t
        if m := re.match(r'visit (\d+) asked, (\d+) ms, slot (\d+)\+(\d+)', what):
            asked = t
            visits[m[1]] = visits.get(m[1], 0) + 1
        elif m := re.match(r'there, (\d+) ms left, slot (\d+)\+(\d+)', what):
            if asked:
                way.append(t - asked)
            there = t
            where[int(m[2])] = where.get(int(m[2]), 0) + 1
        elif what.startswith('there too late'):
            late += 1
        elif what.startswith('home'):
            if there:
                stay.append(t - there)
            there = asked = None
        elif m := re.match(r'frame waited (-?\d+) us', what):
            waited.append(int(m[1]) / 1000)
        elif m := re.match(r'heard (\w+) (\d+): air (-?\d+) ms ago, .*clock off (-?\d+) us', what):
            heard[m[1]] = heard.get(m[1], 0) + 1
            air.append(int(m[3]))
            off.append(abs(int(m[4])) / 1000)
            if heard_at:
                gaps.append(t - heard_at)
            heard_at = t
        elif m := re.match(r'data out \d+: (.*)', what):
            sent[m[1]] = sent.get(m[1], 0) + 1
        elif re.match(r'data out \d+, ', what):
            sent['handed over'] = sent.get('handed over', 0) + 1
            if m := re.search(r', packets (\d+)', what):           # images from 29 December on: several packets in one frame
                sent['packets in them'] = sent.get('packets in them', 0) + int(m[1])
        elif what.startswith('data in'):
            came += 1
    span = max(1, last - first)
    print(f'{name}: {span / 1000:.1f} s')
    print(f'  visits: {visits}, {late} too late; the way there {middle(way)} ms in the middle, {middle(way, .9)} at 90 %, {max(way, default=0)} at most')
    print(f'  on AirDrop\'s channel {sum(stay) * 100 // span} % of the time, a stay {middle(stay)} ms in the middle; arrived in slots {dict(sorted(where.items()))}')
    print(f'  heard: {heard}, {sum(heard.values()) * 1000 / span:.1f} a second; the longest silence {max(gaps, default=0)} ms')
    print(f'  a frame waited for the driver {middle(waited):.1f} ms in the middle, {middle(waited, .9):.1f} at 90 %, {max(waited, default=0):.1f} at most')
    print(f'  the rhythm was put right by {middle(off):.1f} ms in the middle, {middle(off, .9):.1f} at 90 %, {max(off, default=0):.1f} at most')
    print(f'  data: out {sent}, in {came}')
