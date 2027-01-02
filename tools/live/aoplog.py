"""aoplog.py   the words of aoplog.sh as text, from the standard input."""
import re
import struct
import sys

ENTRIES, TICKS = 59, 19.2e6

def read(text):
    words = [int(w, 16) for w in re.findall(r'(?<![0-9a-fx])[0-9a-f]{8}(?![0-9a-f])', text)]
    if len(words) < 256:
        raise SystemExit('only %d of 256 words: %s' % (len(words), text[:200]))
    entries = []
    for n in range(ENTRIES):
        time, one, two, value = words[4 * n:4 * n + 4]
        entries.append((n, time, struct.pack('<II', one, two).decode('latin1').replace('\0', '.'), value))
    return entries, words[4 * ENTRIES:256]

def in_order(entries):
    """It is a ring: the oldest is where the time falls back."""
    for n in range(1, len(entries)):
        if (entries[n][1] - entries[n - 1][1]) & 0xffffffff > 0x80000000:
            return entries[n:] + entries[:n]
    return entries

if __name__ == '__main__':
    entries, counters = read(sys.stdin.read())
    last = None
    for n, time, name, value in in_order(entries):
        print('%2d %12.6f %+12.1f us  %-8s %08x' % (n, time / TICKS, 0 if last is None else ((time - last) & 0xffffffff) / TICKS * 1e6, name, value))
        last = time
    print('counters', ' '.join('%x' % c for c in counters))
