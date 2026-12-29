#!/bin/bash
# tools/live/dectest.sh STARTS [NAME=VALUE...]: sets debug.baldur_NAME on the tablet's macOS and starts the hardware decoder STARTS times (decstart.m), with sound,
# 0.4 s each and 1.8 s of rest, so that the driver switches the decoder off in between (REST=0.3: it stays on). Prints every tenth start, and DOWN with the last one when the tablet stops
# answering (with baldur-hang=2 it then restarts into Android by itself). Stops by itself above 43 C of the battery. For backlog item 47.
set -u
cd "$(dirname "$0")/../.." || exit 1
n=$1; shift; t=tools/live/tablet.sh log=$(mktemp "${TMPDIR:-/tmp}/dectest.XXXXXX"); trap 'rm -f "$log"' EXIT
command=""; for s in "$@"; do command="$command sysctl debug.baldur_${s%%=*}=${s#*=} >/dev/null || echo REFUSED ${s%%=*};"; done
for v in mem cpuidle wifi_link gpupower gpuidle panel_fbc; do command="$command printf '$v=%s ' \$(sysctl -n debug.baldur_$v);"; done
heat="ioreg -rn AppleSmartBattery | awk '/\"Temperature\" /{print int(\$NF / 100)}'"
command="$command echo; ~/.y700/bright 0 0 >/dev/null; osascript -e 'set volume output volume 6'; left=$n; while [ \$left -gt 0 ]; do c=\$($heat); echo \"battery \$c C, kernel messages \$(sysctl -n debug.oslog_msgbuf_msgcount)\"
    [ \$c -lt 43 ] || { echo too warm; exit 4; }; k=20; [ \$left -lt 20 ] && k=\$left
    ~/.y700/dec/decstart ~/.y700/dec/av1-720p60.mp4 \$k 0.4 ${REST-1.8} ${SOUND-/System/Library/Sounds/Submarine.aiff} 2>/dev/null; left=\$((left - k)); done; echo finished"
$t -o ServerAliveInterval=2 -o ServerAliveCountMax=4 "$command" > "$log" 2>&1
code=$?
grep -E '=|REFUSED|warm|finished| [1-9][0-9]* wrong' "$log" | tail -12
echo "$(grep -c 'pictures, 0 bad, status 0' "$log") good starts, $(grep 'battery' "$log" | tail -1), last: $(grep pictures "$log" | tail -1)"
grep -q finished "$log" || { echo "DOWN $(date +%T) (exit $code)"; exit 3; }
