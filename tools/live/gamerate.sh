#!/bin/bash
# tools/live/gamerate.sh NAME SECONDS ORDER...: what the running program NAME gets done with debug.baldur_gpu_order at each value, one after the other: its jobs and
# WindowServer's a second, the GPU's and the processors' share, temperatures. The last value stays.
cd "$(dirname "$0")/../.." || exit 1
name=$1 seconds=$2; shift 2
{ printf 'N=%q T=%q O=(%s)\n' "$name" "$seconds" "$*"; cat <<'TABLET'
P=$(pgrep -x "$N") || { echo "$N does not run"; exit 1; }; W=$(pgrep -x WindowServer)
row() { sysctl -n debug.baldur_gpu_programs | awk -v p=$1 '$1 == p {print $2, $3}'; }
cpu() { ps -o time= -p $P | awk -F: '{s = 0; for (i = 1; i <= NF; ++i) s = s * 60 + $i; print s}'; }
for o in $O; do
  sysctl -w debug.baldur_gpu_order=$o > /dev/null; sleep 3
  a="$(row $P) $(row $W) $(cpu)"; sleep $T; b="$(row $P) $(row $W) $(cpu)"
  echo "$a $b" | awk -v t=$T -v o=$o '{printf "order %s: %5.1f jobs/s, GPU %4.1f %%; WindowServer %5.1f jobs/s; processors %5.1f %%; ", o, ($7-$2)/t, ($6-$1)/t/10, ($9-$4)/t, ($10-$5)*100/t}'
  sysctl -n debug.baldur_gpu_clock | grep -o "GPU [0-9.]* C, processors [0-9.]* C, battery [0-9.]* C"
done
TABLET
} > "${TMPDIR:-/tmp}/gamerate.$$"
perl -e 'alarm 115; exec @ARGV' tools/live/tablet.sh "$(cat "${TMPDIR:-/tmp}/gamerate.$$")"; rm -f "${TMPDIR:-/tmp}/gamerate.$$"
