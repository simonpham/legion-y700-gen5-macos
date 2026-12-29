#!/bin/bash
# tools/live/scroll.sh SECONDS COMMAND...   scroll.html in the tablet's test Chrome (chrome.sh start), once after each COMMAND run on the tablet: how many pictures come late
cd "$(dirname "$0")/../.." || exit 1
s=${1:?seconds}; shift
tools/live/tablet.sh 'cat > ~/.y700/scroll.html' < tools/live/scroll.html
# The panel's own count of pictures. It stands still while the panel is dark, and macOS does not know that when the power key did it: then the page's numbers mean nothing.
shown='ioreg -l -w0 | sed -n "s/.*\"BaldurPanel\" = .* \([0-9]*\) shown.*/\1/p" | head -1'
for c in "$@"; do
    tools/live/tablet.sh "a=\$($shown); ($c) >/dev/null 2>&1; (caffeinate -u -d -t $((s + 5)) >/dev/null 2>&1 &)
        id=\$(curl -s -X PUT \"http://127.0.0.1:9222/json/new?file:///Users/\$USER/.y700/scroll.html\" | sed -n 's/.*\"id\": \"\\([^\"]*\\)\".*/\\1/p' | head -1); sleep $s
        curl -s http://127.0.0.1:9222/json/list | grep -o 'every .*ms' | head -1; curl -s http://127.0.0.1:9222/json/close/\$id >/dev/null; b=\$($shown)
        [ \"\$b\" -gt \"\$a\" ] && echo \"panel lit: \$((b - a)) pictures shown\" || echo \"DOES NOT COUNT: no picture reached the panel (\$(sysctl -n debug.baldur_screen 2>/dev/null))\"" | sed "s|^|$c: |"
done
