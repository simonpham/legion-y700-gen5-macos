#!/bin/bash
# tools/live/spy.sh "PROGRAM IN /Applications" [SECONDS [NAME=VALUE...]]: start a program on the tablet with tools/texspy in it, its window in front and the
# sound off, and tell what it did in the last 5 seconds: frames and calls, what macOS measured, the driver's pool. Closes it afterwards. The library must be there:
#   base64 < local/texspy/texspy.dylib | tools/live/tablet.sh 'base64 -d > ~/.y700/texspy.dylib'
app=$1; secs=${2:-50}; shift 2 2>/dev/null
here=$(cd "$(dirname "$0")" && pwd)
{ printf 'APP=%q; SECS=%q; EXTRA=%q\n' "$app" "$secs" "$*"; cat <<'REMOTE'
osascript -e "set volume output muted true"; rm -f /tmp/spy.txt; cd /tmp
for v in ${=EXTRA}; do export $v; done
TEXSPY_BONJOUR=1 TEXSPY_OUT=/tmp/spy.txt DYLD_INSERT_LIBRARIES=$HOME/.y700/texspy.dylib "/Applications/$APP.app/Contents/MacOS/$APP" >/tmp/spy.out 2>/tmp/spy.err </dev/null &!
sleep 6; open -a "/Applications/$APP.app"; sleep $((SECS - 6))
P=$(pgrep -x "$APP"); [ -n "$P" ] || { echo "it does not run"; tail -5 /tmp/spy.err; }
ps -o %cpu=,rss= -p $P | awk '{printf "%s %% of a core, %.1f GB\n", $1, $2 / 1048576}'
sysctl -n debug.baldur_gpu_clock | grep -o "GPU [0-9.]* C, processors [0-9.]* C, battery [0-9.]* C"
/usr/bin/log show --last 20s --info --debug --predicate "processID == $P AND eventMessage CONTAINS \"nmv2-pass-emit\"" 2>/dev/null | grep -o "pool_h=[0-9]*\|pool_m=[0-9]*\|pool_ri=[0-9]*\|old_[a-z]*=[0-9]*" | tail -5 | tr '\n' ' '; echo
kill $P; sleep 1; pgrep -x "$APP" >/dev/null && echo "still runs"; osascript -e "set volume output muted false"
awk '/^== texspy/ {t = ""} {t = t $0 "\n"} END {printf "%s", t}' /tmp/spy.txt | cut -c1-170 | head -14
REMOTE
} > "${TMPDIR:-/tmp}/spy.$$"
"$here/tablet.sh" "$(cat "${TMPDIR:-/tmp}/spy.$$")"; rm -f "${TMPDIR:-/tmp}/spy.$$"
