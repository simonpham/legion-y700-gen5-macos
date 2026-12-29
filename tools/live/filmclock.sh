#!/bin/bash
# tools/live/filmclock.sh SECONDS CLIP...: how high the graphics clock is while one of decstart's clips (~/.y700/dec) plays in the tablet's test Chrome (chrome.sh start),
# from the driver's own totals (debug.baldur_gpu_clock): the clock's average, how busy the GPU was, and what the tablet drew. "none": the same page without a film.
cd "$(dirname "$0")/../.." || exit 1
s=${1:?seconds}; shift
tools/live/tablet.sh 'cat > ~/.y700/film.html' < tools/live/film.html
home=$(tools/live/tablet.sh 'echo $HOME')
for clip in "$@"; do
    id=$(curl -s -m 5 -X PUT "http://127.0.0.1:9222/json/new?file://$home/.y700/film.html?clip=$clip" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])')
    sleep 6
    tools/live/tablet.sh "a=\$(sysctl -n debug.baldur_gpu_clock); p=\$(sysctl -n debug.baldur_gpu_programs | tr '\n' '~'); w=0; for i in \$(seq $s); do sleep 1; w=\$((w + \$(sysctl -n debug.baldur_draw))); done; echo \"\$a\"; sysctl -n debug.baldur_gpu_clock; echo \"\$((w / $s)) mW\"" > /tmp/filmclock.$$
    title=$(curl -s -m 5 http://127.0.0.1:9222/json/list | python3 -I -c 'import json,sys; i=sys.argv[1]; print([t["title"] for t in json.load(sys.stdin) if t["id"]==i][0])' "$id")
    python3 -I - "$clip" "$title" /tmp/filmclock.$$ <<'PY'
import re,sys
clip,title,file=sys.argv[1:]; lines=open(file).read().strip().split('\n')
t=[[int(x) for x in re.search(r'total (\d+) ms, (\d+) MHz ms',l).groups()] for l in lines if 'total' in l]
ms,mhz=t[1][0]-t[0][0],t[1][1]-t[0][1]
print(f"{clip:28} {mhz/ms if ms else 0:5.0f} MHz on average, power on for {ms/1000:.1f} s; {lines[-1]}; {title}; now {lines[-2][:90]}")
PY
    curl -s -m 5 "http://127.0.0.1:9222/json/close/$id" >/dev/null; rm -f /tmp/filmclock.$$; sleep 2
done
