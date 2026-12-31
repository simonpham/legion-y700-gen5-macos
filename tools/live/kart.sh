#!/bin/bash
# kart.sh [ENV=VALUE...]: SuperTuxKart's own benchmark on the tablet (~/.y700/games/SuperTuxKart.app, OpenGL), muted, in a window of SIZE (1280x720), and what
# the chip did meanwhile. OPTIONS: more of the game's own words. TRY=1: with the driver in ~/.y700/try (trydriver.sh; the game's copy has to be signed again for that,
# codesign -f -s - --deep). The game says: average of all pictures, then what 99 %, 95 % and half of the time reach.
cd "$(dirname "$0")" || exit 1
# shellcheck disable=SC2016
[ -z "$TRY" ] || set -- "$@" 'DYLD_INSERT_LIBRARIES=$HOME/.y700/trydriver.dylib' 'TRYDRIVER=$HOME/.y700/try/NMAdrenoMetal.bundle'
./tablet.sh "cd ~/.y700/games; /Applications/Y700.app/Contents/MacOS/Y700 --tell BaldurIdleDark no >/dev/null 2>&1; osascript -e 'set volume output muted true'
pkill -x supertuxkart; sleep 1; a=\$(sysctl -n debug.baldur_gpu_clock); before=\$(date +%s)
${*:+export $*;} ./SuperTuxKart.app/Contents/MacOS/supertuxkart --windowed --screensize=${SIZE:-1280x720} --benchmark $OPTIONS > /tmp/stk.out 2> /tmp/stk.err < /dev/null &
for i in \$(seq 30); do sleep 1; grep -qa 'benchmark_black_forest.replay' /tmp/stk.out && break; done; sleep 12
for i in 1 2 3; do sysctl -n debug.baldur_gpu_clock | sed 's/; memory.*GPU/; GPU/; s/; total.*//'; sysctl -n debug.baldur_cpu_pictures | cut -c1-150; ps -Ao %cpu,comm | grep 'supertuxkar[t]' | awk '{print \$1\" % of a core\"}'; sleep 5; done
sysctl -n debug.baldur_gpu_programs | head -4 | cut -c1-200
for i in \$(seq 60); do pgrep -x supertuxkart >/dev/null || break; sleep 1; done
grep -a 'Profiler: Frame count' /tmp/stk.out | sed 's/.*Profiler: //' | awk -F\"'\" '{printf \"%s; average %.1f\n\", \$0, \$2*1000/\$4}'; pkill -x supertuxkart; osascript -e 'set volume output muted false'"
