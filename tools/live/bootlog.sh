#!/bin/bash
# tools/live/bootlog.sh > FILE     the boot loader's own log of this start (XBL and UEFI, 64 KB at 0x81ce4000), read only. Needs a test image (baldur-powerlab=1).
# Only that part: the region's first part (from 0x81c80000) belongs to the power controller, and reading it stops the tablet.
cd "$(dirname "$0")/../.." || exit 1
perl -e 'alarm 110; exec @ARGV' tools/live/tablet.sh 'bash -s' <<'IN' | python3 -I -c '
import sys
out=bytearray()
for w in sys.stdin.read().split(): out+=int(w,16).to_bytes(4,"little")
sys.stdout.buffer.write(out)'
for ((a = 0x81ce4000; a < 0x81cf4000; a += 256)); do sysctl -w "debug.baldur_powerlab=read $(printf %x $a) 64" >/dev/null; sysctl -n debug.baldur_powerlab; done
IN
