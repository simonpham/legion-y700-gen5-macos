#!/usr/bin/env python3
"""panic-names.py LOG KERNEL: gives the addresses in a panic's record (pc, lr, [callers]) their functions' names.

LOG is a msgbuf.txt that tools/pull-log.sh fetched, KERNEL the symbol file of exactly the build that ran (port: logs/symbols/kernel-build<N>).
Old ones are packed: xz -dk kernel-build<N>.xz first; SHA256SUMS beside them has the checksums of the unpacked files.
The tablet's kernel is the finished one and lies elsewhere than its symbol file: give the distance with --shift
(0x3b64000 for builds 63 and 64, 0x3b64000 for 65, 0x3b64000 for 66 to 73: _boot_log_failed in kernel/kernel.macho less the one in the symbol file). Reads only."""
import bisect, re, subprocess, sys

def symbols(path):
    out = subprocess.run(['xcrun', 'nm', path], capture_output=True, text=True).stdout
    found = sorted((int(p[0], 16), p[2]) for p in (l.split() for l in out.splitlines()) if len(p) == 3 and p[1] not in 'UuAa')
    return [a for a, _ in found], [n for _, n in found]

def whole(v):                                   # without the signature, which the kernel puts into bits 38 and up of a return address
    return v | 0xffffffc000000000 if v >> 55 & 1 else v

def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--shift=')]
    shift = next((int(a[8:], 0) for a in sys.argv[1:] if a.startswith('--shift=')), 0)
    if len(args) != 2: sys.exit(__doc__)
    text = open(args[0], 'rb').read().decode('utf-8', 'replace')
    at = text.rfind('[boot_log] at panic')
    if at < 0: sys.exit('no panic in this log')
    text = text[at:]
    places, names = symbols(args[1])
    if not places: sys.exit('no symbols in ' + args[1])
    def name(v):
        i = bisect.bisect_right(places, v - shift) - 1
        return f'{names[i]}+{v - shift - places[i]:#x}' if i >= 0 and v - shift - places[i] < 1 << 20 else '?'
    for label, value in re.findall(r'\b(pc|lr)\s*:?\s+0x([0-9a-f]{16})', text)[:2]:
        v = whole(int(value, 16))
        print(f'{label:8} {v:016x} {name(v)}')
    for line in re.findall(r'\[callers\] ([0-9a-f ]+)', text):
        for v in (whole(int(x, 16)) for x in line.split()): print(f'caller   {v:016x} {name(v)}')
    for line in [l for l in text.splitlines() if l.startswith('[last]')][-40:]: print(line)
    for line in [l for l in text.splitlines() if l.startswith('[cores]')]: print(line)

main()
