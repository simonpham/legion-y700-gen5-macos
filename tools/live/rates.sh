#!/bin/bash
# tools/live/rates.sh [HZ...]: changes the built-in display's refresh rate on the tablet, one after the other (90 120 60 120 90 120), and prints after each what
# the driver measured: lines, late periods, refused changes, how far the two halves are apart. About 15 s a rate. The rate macOS had comes back by itself.
# It counts only when pictures reach the glass: "shown" has to go up. After each change it also says whether the light has jumped (BACKLOG 55): macOS itself
# must not touch it. Move the slider off the bottom first, or run ~/.y700/bright 0.3 0: at the very bottom a wrong factor does not show.
cd "$(dirname "$0")/../.." || exit 1
[ $# -gt 0 ] || set -- 90 120 60 120 90 120
tools/live/tablet.sh "bash -s $*" <<'IN'
panel() { ioreg -l -w0 | grep -m1 '"BaldurPanel"' | sed 's/.*= //'; }
light() { ioreg -r -c AppleARMBacklight -l -w0 | grep -m1 -o '"BrightnessMilliNits"={[^}]*}' | sed 's/.*"value"=//; s/}//'; }
lit() { now=$(light); [ $((now * 2)) -lt "$was" ] || [ "$now" -gt $((was * 2)) ] && echo "   THE LIGHT JUMPED: $was -> $now millinits"; was=$now; }
(nohup caffeinate -u -d -t $(($# * 16 + 30)) >/dev/null 2>&1 &)
/Applications/Y700.app/Contents/MacOS/Y700 --tell BaldurIdleDark no >/dev/null 2>&1
sleep 2; was=$(light); echo "before: $(panel), light $was millinits"
for hz; do
    ~/.y700/mode "$hz" 13 & sleep 2; lit; sleep 10.5
    echo "$hz: $(panel)"
    wait
done
sleep 2; lit; sleep 9; echo "after: $(panel), light $(light) millinits"
IN
