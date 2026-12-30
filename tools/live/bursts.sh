#!/bin/bash
# tools/live/bursts.sh SECONDS LOADS COMMAND...   bursts.html in the tablet's test Chrome (chrome.sh start), once after each COMMAND run on the tablet: pictures that
# come late, the clock's average and what the tablet draws. LOADS "ms": how many rounds take a millisecond; otherwise A,B,C.
cd "$(dirname "$0")/../.." || exit 1
s=${1:?seconds}; loads=${2:?loads}; shift 2
tools/live/tablet.sh 'cat > ~/.y700/bursts.html' < tools/live/bursts.html
for c in "$@"; do
    tools/live/tablet.sh "($c) >/dev/null 2>&1; (caffeinate -u -d -t $((s + 5)) >/dev/null 2>&1 &)
        id=\$(curl -s -X PUT \"http://127.0.0.1:9222/json/new?file:///Users/\$USER/.y700/bursts.html%23$loads\" | sed -n 's/.*\"id\": \"\\([^\"]*\\)\".*/\\1/p' | head -1); sleep 4
        a=\$(sysctl -n debug.baldur_gpu_clock); w=0; n=0; for i in \$(seq $((s - 4))); do sleep 1; w=\$((w + \$(sysctl -n debug.baldur_draw | grep -o '[0-9]*' | head -1))); n=\$((n + 1)); done; b=\$(sysctl -n debug.baldur_gpu_clock)
        curl -s http://127.0.0.1:9222/json/list | grep -o 'every.*' | head -1 | tr -d '\",'; curl -s http://127.0.0.1:9222/json/close/\$id >/dev/null
        echo \"\$a|\$b\" | sed 's/.*total \\([0-9]*\\) ms, \\([0-9]*\\) MHz ms.*|.*total \\([0-9]*\\) ms, \\([0-9]*\\) MHz ms.*/\\1 \\2 \\3 \\4/' | awk -v w=\$w -v n=\$n '{printf \"%d MHz on average, %d mW\\n\", (\$4-\$2)/(\$3-\$1), w/n}'" | sed "s|^|$c: |"
done
