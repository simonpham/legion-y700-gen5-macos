#!/bin/bash
# tools/live/profile.sh OUT [QUERY]: which functions the graphics process of the tablet's test Chrome spends its time in while load.html draws (QUERY as there,
# default only=flat&fps=60). OUT.txt is the raw profile, hot.py makes shares of it. About a minute. `sample` first loads symbols for some seconds, so
# the page draws for 32 s; "footprint" in OUT.txt near 50 MB means that the page was gone already. WindowServer cannot be read this way (not our user).
set -eu
here=$(cd "$(dirname "$0")" && pwd); out=${1:?file}; q=${2:-only=flat&fps=60}
"$here/chrome.sh" start; trap '"$here/chrome.sh" stop' EXIT
"$here/load.sh" tablet 32 "$q" > "$out.load" 2>&1 & load=$!
sleep 11
"$here/tablet.sh" 'g=$(pgrep -f "user-data-dir=/tmp/y700-chrome.*type=gpu-process|type=gpu-process.*user-data-dir=/tmp/y700-chrome" | head -1); sample $g 6 1 -mayDie -file /tmp/y700-gpu.txt >/dev/null 2>&1; cat /tmp/y700-gpu.txt; rm -f /tmp/y700-gpu.txt' > "$out.txt"
wait $load || true
cut -c1-220 "$out.load"; python3 -I "$here/hot.py" "$out.txt" 20
