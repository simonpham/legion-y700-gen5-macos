"""chipcount.py   how often and how long the whole chip (aosd), its main supply (cxsd) and the memory (ddr) were off since the start, from the lab's answer
(tools/live/lab.sh 'read c3f0048 28') on the standard input. Eight words each: name, count, last time in, last time out, time in total (two words each, 19.2 MHz)."""
import re
import sys

words = [int(w, 16) for w in re.findall(r'(?<![0-9a-fx])[0-9a-f]{8}(?![0-9a-f])', sys.stdin.read())]
for name, mark in ('aosd', 0x64736f61), ('cxsd', 0x64737863), ('ddr', 0x20726464):
    at = words.index(mark) if mark in words else len(words)
    if at + 7 < len(words):
        print('%-4s %6u times %10.1f s' % (name, words[at + 1], (words[at + 6] | words[at + 7] << 32) / 19.2e6))
    else:
        print(name, 'not read')
