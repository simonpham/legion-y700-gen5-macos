#!/bin/bash
# WindowServer is looked into only with the boot word, twice, and after everything else is done.
. "$(dirname "$0")/tune_stand.sh"
start() { rm -f "$tmp/sampled" "$tmp/jobs" "$tmp/asked"; P=$tmp sh "$tmp/tune.sh"; }
echo '"boot-args" = "baldur-bell=1 baldur-sleep=3"' > "$tmp/chosen"
start; [ ! -e "$tmp/sampled" ] || { echo "FAIL: without the word"; exit 1; }
echo '"boot-args" = "baldur-sample=1 baldur-sleep=3"' > "$tmp/chosen"
start
[ "$(cat "$tmp/sampled")" = "WindowServer 5 /Users/Shared/baldur-windowserver-1.txt
WindowServer 5 /Users/Shared/baldur-windowserver-2.txt" ] || { echo "FAIL: with it: $(cat "$tmp/sampled" 2>/dev/null)"; exit 1; }
grep -q "session-restorer" "$tmp/jobs" || { echo "FAIL: the jobs were left out"; exit 1; }
echo "tune.sh, a look into WindowServer: ok"
