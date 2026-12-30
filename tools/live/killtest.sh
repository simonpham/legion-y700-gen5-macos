#!/bin/bash
# tools/live/killtest.sh [SECONDS [MIB]]: a program is killed while the tablet's graphics chip is in the middle of its job of SECONDS (default 5, a control with
# 0.5 runs first). Its memory (MIB, default 1024) must come back once the job is over. "STAYS TAKEN" = it is gone until the next restart. ~40 s
set -u
cd "$(dirname "$0")/../.." || exit 1
here=local/killtest; mkdir -p $here; from=tools/killtest/killtest.mm
[ $here/killtest -nt $from ] || { xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o $here/killtest $from && codesign -s - -f $here/killtest 2> /dev/null; } || exit 1
sum=$(shasum -a 256 < $here/killtest | cut -c1-64)
[ "$(tools/live/tablet.sh 'shasum -a 256 < ~/.y700/killtest 2>/dev/null' | cut -c1-64)" = "$sum" ] || base64 < $here/killtest | tools/live/tablet.sh 'base64 -d > ~/.y700/killtest && chmod +x ~/.y700/killtest' || exit 1
tools/live/tablet.sh 'mib='"${2:-1024}"'; bad=0
free() { vm_stat | awk "/Pages (free|inactive|speculative|purgeable)/ {gsub(/[^0-9]/,\"\",\$NF); s+=\$NF} /page size/ {p=\$8} END {printf \"%d\", s*p/1048576}"; }
taken() { sysctl -n debug.baldur_gpu_memory | sed -E "s/.*longest [0-9]+, ([0-9]+) MB; unmap.*longest [0-9]+, ([0-9]+) MB.*/\\1 \\2/" | awk "{print \$1-\$2}"; }
sysctl -n debug.baldur_gpu_hang_rule | cut -c1-120
for s in 0.5 '"${1:-5}"'; do
  t0=$(taken); f0=$(free); ~/.y700/killtest $s $mib > /tmp/killtest.txt 2>/dev/null & p=$!
  for i in $(seq 150); do grep -q running /tmp/killtest.txt && break; sleep 0.1; done; cat /tmp/killtest.txt; t1=$(taken)
  kill -9 $p; wait $p 2>/dev/null; sleep $((${s%.*} + 6)); t2=$(taken); f2=$(free); left=$((t2 - t0))
  echo "mapped: $t0 MB before, $t1 with it, $t2 after; free memory $f0 MB before, $f2 after"
  if [ $((t1 - t0)) -lt $((mib / 2)) ]; then echo "DOES NOT COUNT: it never had its memory"; bad=1; elif [ $left -gt $((mib / 2)) ]; then echo "killed in a job of $s s: $left MB STAYS TAKEN"; bad=1; else echo "killed in a job of $s s: the memory is back"; fi
done
exit $bad'
