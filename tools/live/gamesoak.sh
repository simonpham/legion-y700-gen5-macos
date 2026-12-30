#!/bin/bash
# tools/live/gamesoak.sh "PROGRAM IN /Applications" [SECONDS [LINE EVERY]]: a game for minutes on the battery, the cable's charging held off: how fast, how warm, how
# much power? Uses tools/texspy like spy.sh, sound off, window in front. Ends early when the battery reaches 43 C. A line each: seconds, frames a second and the longest gap, clock of
# the GPU and what heat allows, temperatures (GPU, processors, battery), power, charge.
app=$1; secs=${2:-600}; every=${3:-30}
here=$(cd "$(dirname "$0")" && pwd)
{ printf 'APP=%q; SECS=%q; EVERY=%q\n' "$app" "$secs" "$every"; cat <<'REMOTE'
osascript -e "set volume output muted true"; rm -f /tmp/spy.txt; cd /tmp
(nohup caffeinate -u -d -t $((SECS + 60)) >/dev/null 2>&1 &)
sysctl -w debug.baldur_on_battery=$((SECS + 30 > 1200 ? 1200 : SECS + 30)) >/dev/null
TEXSPY_BONJOUR=1 TEXSPY_OUT=/tmp/spy.txt DYLD_INSERT_LIBRARIES=$HOME/.y700/texspy.dylib "/Applications/$APP.app/Contents/MacOS/$APP" >/tmp/spy.out 2>/tmp/spy.err </dev/null &!
sleep 6; open -a "/Applications/$APP.app"; t0=$(date +%s); why="the time is over"
while [ $(($(date +%s) - t0)) -lt $SECS ]; do
  sleep $EVERY
  P=$(pgrep -x "$APP") || { why="the program has gone"; tail -3 /tmp/spy.err; break; }
  h=$(sysctl -n debug.baldur_gpu_clock)
  b=$(echo "$h" | sed -n 's/.*battery \([0-9]*\)\.\{0,1\}\([0-9]\{0,1\}\).*/\1\2/p' | head -1)
  echo "$(($(date +%s) - t0)) s: $(grep "frames/s" /tmp/spy.txt | tail -$((EVERY / 5)) | awk '{f += $1; n++; if ($5 > g) g = $5} END {printf "%.0f frames/s, longest gap %.0f ms", f / (n ? n : 1), g}'), $(echo "$h" | sed -n 's/^\([0-9]* MHz\), heat allows \([0-9]*\).*/\1 (up to \2)/p' | head -1), $(echo "$h" | grep -o "GPU [0-9.]* C, processors [0-9.]* C, battery [0-9.]* C" | head -1), $(sysctl -n debug.baldur_draw) mW, $(ioreg -rn AppleSmartBattery | sed -n 's/.*"CurrentCapacity" = \([0-9]*\).*/\1/p' | head -1) %"
  [ "${b:-0}" -ge 430 ] && { why="battery at 43 C"; break; }
done
echo "ended: $why"; pkill -x "$APP"; sysctl -w debug.baldur_on_battery=0 >/dev/null; osascript -e "set volume output muted false"
REMOTE
} > "${TMPDIR:-/tmp}/soak.$$"
"$here/tablet.sh" "$(cat "${TMPDIR:-/tmp}/soak.$$")"; rm -f "${TMPDIR:-/tmp}/soak.$$"
