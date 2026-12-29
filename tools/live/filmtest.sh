#!/bin/bash
# tools/live/filmtest.sh STARTS [NAME=VALUE...]: sets the switches debug.baldur_NAME on the tablet, then starts the same YouTube film STARTS times in a Chrome of its
# own, 9 s each with a rest in between, so that the video decoder sleeps and wakes. For backlog item 47. Needs macOS running. Prints one line a start and
# "DOWN" when the tablet no longer answers: with baldur-hang=2 it then restarts into Android by itself. Stops above 43 C of the battery.
set -u
cd "$(dirname "$0")/../.." || exit 1
n=$1; shift; t=tools/live/tablet.sh out=$(mktemp -d "${TMPDIR:-/tmp}/filmtest.XXXXXX"); trap 'rm -rf "$out"' EXIT
set_=""; show=""; for s in "$@"; do set_="$set_ sysctl debug.baldur_${s%%=*}=${s#*=} >/dev/null || echo REFUSED ${s%%=*};"; done
for v in mem cpuidle wifi_link gpupower gpuidle; do show="$show printf '$v=%s ' \$(sysctl -n debug.baldur_$v);"; done
perl -e 'alarm 25; exec @ARGV' $t "$set_ osascript -e 'set volume output volume 6'; ~/.y700/bright 0 0 >/dev/null; $show echo; uptime | sed 's/,.*//'" || exit 1
tools/live/chrome.sh start </dev/null 2>&1 | tail -1
for i in $(seq "$n"); do
    perl -e 'alarm 24; exec @ARGV' node tools/live/play.mjs "${FILM:-https://www.youtube.com/watch?v=aqz-KE-bpKQ}" "${PLAY:-9}" "$out/f$i" > "$out/$i" 2>&1
    echo "start $i $(date +%T): $(grep STATE "$out/$i" | tail -1 | grep -oE 't=[0-9.]+|[0-9]+x[0-9]+ |frames=[0-9]+|dropped=[0-9]+|does not answer' | tr '\n' ' ')"
    tools/live/up.sh >/dev/null || tools/live/up.sh >/dev/null || { echo "DOWN after start $i, $(date +%T)"; exit 3; }
    curl -s -m 4 -X PUT 'http://127.0.0.1:9222/json/new?about:blank' -o /dev/null; sleep "${REST:-4}"
done
c=$(perl -e 'alarm 15; exec @ARGV' $t 'ioreg -rn AppleSmartBattery | awk "/\"Temperature\" /{print \$NF}"'); echo "all $n started, battery $((c / 100)) C"
