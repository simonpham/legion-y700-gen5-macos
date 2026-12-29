#!/usr/bin/env python3
"""compare.py APPLE OURS: how far the planes that planartest FILE wrote on two GPUs are apart, in steps of the format (8 or 10 bits); 1 is rounding.

In the pass over an existing picture only what was drawn over is compared. Beside it Apple's GPU filters the colour samples of every tile it loads once
more; ours must leave them alone, so that a picture that is drawn on again and again does not blur."""
import struct
import sys

W, H = 256, 128
PASSES = ('one colour', 'gradient', 'half, over a clear', 'half, over the picture', 'clear alone')
DRAWN = (100, 40, 160, 90)                                  # planartest.m's scissor of the fourth pass


def planes(path):
    with open(path, 'rb') as file:
        data = file.read()
    out, at = {}, 0
    for size in (1, 2):
        for kind in PASSES:
            for plane, rows in (('Y', H), ('CbCr', H // 2)):
                raw = data[at:at + W * size * rows]
                at += len(raw)
                out[size, kind, plane] = list(raw) if size == 1 else [v >> 6 for v in struct.unpack(f'<{W * rows}H', raw)]
    assert at == len(data), (at, len(data))
    return out


def drawn(plane, i):
    x, y = i % W, i // W * (1 if plane == 'Y' else 2)       # a row of CbCr has as many samples as one of Y, for two rows of the picture
    return DRAWN[0] <= x < DRAWN[2] and DRAWN[1] <= y < DRAWN[3]


apple, ours = planes(sys.argv[1]), planes(sys.argv[2])
wrong = 0
for (size, kind, plane), a in apple.items():
    b, over = ours[size, kind, plane], kind == PASSES[3]
    places = [i for i in range(len(a)) if not over or drawn(plane, i)]
    worst = max(abs(a[i] - b[i]) for i in places)
    before = ours[size, PASSES[2], plane]
    touched = sum(b[i] != before[i] for i in range(len(b)) if not drawn(plane, i)) if over else 0
    wrong += worst > 1 or touched > 0
    if worst or touched:
        print(f'{8 if size == 1 else 10} bits, {kind}, {plane}: at most {worst} apart' + (f', {touched} CHANGED BESIDE IT' if touched else ''))
print(f'{len(apple)} planes, {wrong} wrong')
sys.exit(wrong != 0)
