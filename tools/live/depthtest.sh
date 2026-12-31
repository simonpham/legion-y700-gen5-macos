#!/bin/bash
# tools/live/depthtest.sh [CASES] [FIRST]: tools/depthtest on the tablet, random scenes with and without the chip's early depth check: once as the driver
# places them (tiles, mostly) and once all in main memory. Every colour and every depth must be the same, and no scene may be
# refused by the driver (FAILED: both runs would be equal). Ends with the cases that differ or were refused.
set -u
cd "$(dirname "$0")/../.." || exit 1
here=local/depthtest; mkdir -p $here; from=tools/depthtest/depthtest.mm
[ $here/depthtest -nt $from ] || { xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o $here/depthtest $from && codesign -s - -f $here/depthtest 2> /dev/null; } || exit 1
on() { perl -e 'alarm shift; exec @ARGV' "$1" tools/live/tablet.sh "$2"; }
sum=$(shasum -a 256 < $here/depthtest | cut -c1-64)
[ "$(on 20 'shasum -a 256 < ~/.y700/depthtest 2>/dev/null' | cut -c1-64)" = "$sum" ] || base64 < $here/depthtest | on 40 'base64 -d > ~/.y700/depthtest && chmod +x ~/.y700/depthtest' || exit 1
bad=0
for where in tiles memory; do
  force=; [ $where = memory ] && force="NATIVE_METAL_FORCE_SYSMEM=1 "
  on 110 "cd ~/.y700; ${force}./depthtest ${1:-200} ${2:-0} 2>/dev/null > /tmp/dt-with; ${force}NATIVE_METAL_DISABLE_LRZ=1 ./depthtest ${1:-200} ${2:-0} 2>/dev/null > /tmp/dt-without
    grep -c '^case' /tmp/dt-with /tmp/dt-without; grep 'FAILED\|no pipeline\|no shaders' /tmp/dt-with; diff /tmp/dt-with /tmp/dt-without | grep '^[<>]' | head -60" > $here/$where.txt
  a=$(sed -n 's/^.*dt-with://p' $here/$where.txt); b=$(sed -n 's/^.*dt-without://p' $here/$where.txt); d=$(grep -c '^<' $here/$where.txt); f=$(grep -c '^case.*FAILED\|^no ' $here/$where.txt)
  echo "$where: $a and $b scenes, $d differ, $f refused"; [ "${a:-0}" = "${1:-200}" ] && [ "${b:-0}" = "${1:-200}" ] && [ "$d" = 0 ] && [ "$f" = 0 ] || { bad=1; grep '^[<>]\|FAILED\|no ' $here/$where.txt | cut -c1-190 | head -12; }
done
[ $bad = 0 ] && echo "depthtest: every scene drawn, and the early check changes nothing"; exit $bad
