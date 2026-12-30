#!/bin/bash
# tools/live/surfacelock.sh [MS [ROUNDS]]: does IOSurfaceLock wait for the graphics chip on the tablet? First as programs run, then with
# debug.baldur_surface_lock=0 (the Metal driver waits instead, but only for what a job writes: a lock for writing comes too early for one that reads), then with
# neither: that shows what an unfinished picture looks like. The last two have to fail that way. ~25 s
set -u
cd "$(dirname "$0")/../.." || exit 1
here=local/surfacelock; mkdir -p $here; from=tools/surfacelock/surfacelock.mm
[ $here/surfacelock -nt $from ] || { xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -framework IOSurface -o $here/surfacelock $from && codesign -s - -f $here/surfacelock; } || exit 1
sum=$(shasum -a 256 < $here/surfacelock | cut -c1-64)
[ "$(tools/live/tablet.sh 'shasum -a 256 < ~/.y700/surfacelock 2>/dev/null' | cut -c1-64)" = "$sum" ] || base64 < $here/surfacelock | tools/live/tablet.sh 'base64 -d > ~/.y700/surfacelock && chmod +x ~/.y700/surfacelock'
tools/live/tablet.sh 'was=$(sysctl -n debug.baldur_surface_lock 2>/dev/null)
told() { sysctl -n debug.baldur_surface_locks 2>/dev/null | sed "s/ jobs.*//"; }; n=$(told)
echo "== as it is (debug.baldur_surface_lock=$was)"; ~/.y700/surfacelock '"$*"' 2>/dev/null; a=$?
if [ "${was:-0}" = 1 ] && [ "$(told)" -le "$n" ]; then echo "the kernel was never told of a surface: the driver still waits itself"; a=9; fi
[ -n "$was" ] && { sysctl -w debug.baldur_surface_lock=0 >/dev/null; echo "== the driver waits"; ~/.y700/surfacelock '"$*"' 2>/dev/null; b=$?; sysctl -w debug.baldur_surface_lock=$was >/dev/null; }
echo "== nobody waits"; NATIVE_METAL_DISABLE_CAPSYNC=1 ~/.y700/surfacelock '"$*"' 2>/dev/null; c=$?
if [ $a = 0 ] && [ ${b:-2} = 2 ] && [ $c = 3 ]; then echo "surfacelock: PASS"; else echo "surfacelock: FAILED ($a ${b:-2} $c, wanted 0 2 3)"; fi'
