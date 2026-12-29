#!/bin/bash
# tools/live/idlerest.sh [SECONDS]: a tablet nobody touches (backlog item 90, BaldurDesktop/menu/IdleRest.h). Y700.app is told "dark after 1 minute", so macOS's display has to
# sleep 5 minutes after that. Writes the state every 10 s with the watts, wakes the display once like a message would, and puts the owner's setting back.
# Then the power key wakes it. SECONDS (510) is how long all but the key takes; macOS is LOCKED afterwards (a restart gives the desktop back). Nobody may touch the tablet meanwhile.
here=$(cd "$(dirname "$0")" && pwd)
"$here/tablet.sh" "bash -s ${1:-510}" <<'ON'
d=org.baldur.menu; old=$(defaults read $d DarkAfterMinutes 2>/dev/null); defaults write $d DarkAfterMinutes -int 1
trap 'if [ -n "$old" ]; then defaults write $d DarkAfterMinutes -int $old; else defaults delete $d DarkAfterMinutes; fi; echo "the setting is back: ${old:-5}"' EXIT
pkill -x caffeinate; b=$(date +%s); woke=0; slept=0
idle() { ioreg -c IOHIDSystem -d 4 -w0 | awk -F= '/"HIDIdleTime"/ {printf "%d", $2/1e9; exit}'; }
while t=$(( $(date +%s) - b )); [ $t -lt ${1:-510} ]; do
  s=$(sysctl -n debug.baldur_screen); echo "$t s: idle $(idle) s, $s, $(sysctl -n debug.baldur_draw) mW"
  case $s in *macOS*) slept=$((slept+1));; esac
  [ $slept = 6 ] && [ $woke = 0 ] && { woke=1; echo "-- a program wakes the display"; caffeinate -u -t 1 & }
  sleep 10
done
echo "-- the power key, twice: on, and closed again"
for k in on closed; do
  /Applications/Y700.app/Contents/MacOS/Y700 --tell BaldurPowerKey 100 >/dev/null 2>&1; p=$(date +%s)
  for i in 1 2 3 4 5 6 7 8; do sleep 0.5; echo "$k, $i half seconds: $(sysctl -n debug.baldur_screen)"; done | uniq -f 4
  sleep 6; echo "$k, after 10 s: $(sysctl -n debug.baldur_screen), $(ping -c 1 -t 2 "$(route -n get default | awk '/gateway/ {print $2}')" >/dev/null 2>&1 && echo network there || echo no network)"
done
/usr/bin/log show --last 9m --style compact --predicate 'process == "Y700"' 2>/dev/null | grep "Y700:" | sed -E 's/^[0-9-]+ ([0-9:]{8})[^ ]* .*Y700: /\1 /' | tail -6
ON
