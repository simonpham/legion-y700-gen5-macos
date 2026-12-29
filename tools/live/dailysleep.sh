#!/bin/bash
# [LEVEL=1|2|3] [MOST=SECONDS] [TIMES=N] tools/live/dailysleep.sh start [SECONDS] [battery]
#                                                      the tablet closes itself as by its power key, sleeps by itself after 10 s of that (debug.baldur_sleep_after,
#                                                      images from auto9 on) and is opened again after SECONDS (300). battery: the charger's input is held off
#                                                      meanwhile (1200 s awake at the most, its clock stands still asleep), and the battery's counter
#                                                      tells what the rest took: below 10 minutes nothing, an hour is a number
#                                                      LEVEL: 1 the board alone, 2 and 3 macOS itself sleeps; MOST: how long one sleep may last (sleep18 on);
#                                                      TIMES: over after so many sleeps, however long they take (then SECONDS only guards)
#                         result                       what came of it (also while it runs, in one of the breaths between two sleeps)
# The port is a host meanwhile, because a computer at it counts as somebody who uses it: started over Wi-Fi, or with WAY= over the cable, which is back at the
# end. macOS locks itself, only a restart brings the desktop back.
cd "$(dirname "$0")/../.." || exit 1
case $1 in
start) WAY=${WAY-wifi} perl -e 'alarm 25; exec @ARGV' tools/live/tablet.sh "cat > ~/.y700/dailysleep.run; (nohup bash ~/.y700/dailysleep.run ${2:-300} ${3:--} ${LEVEL:--} ${MOST:--} ${TIMES:-0} >~/.y700/dailysleep.txt 2>&1 &); sleep 1; cat ~/.y700/dailysleep.txt" <<'IN'
tell() { /Applications/Y700.app/Contents/MacOS/Y700 --tell "$@" >/dev/null 2>&1; }
say() { echo "$(date +%T) $*"; }
# A press closes a lit tablet and opens a dark one, and macOS darkens its lock screen by itself after some seconds: press until it is as wanted.
press() { for n in 1 2 3; do case "$(sysctl -n debug.baldur_screen)" in "$1") return;; esac; tell BaldurPowerKey 100; sleep 1; done; say "the key does not get it to: $1"; }
look() { say "screen $(sysctl -n debug.baldur_screen); $(sysctl -n debug.baldur_sleeps)"; }
[ "$(sysctl -n debug.baldur_screen)" = lit ] || tell BaldurIdleDark no
[ -z "$3" ] || [ "$3" = - ] || sysctl debug.baldur_sleep_level=$3
[ -z "$4" ] || [ "$4" = - ] || sysctl debug.baldur_sleep_most=$4
before=$(sysctl -n debug.baldur_usb_role); sysctl debug.baldur_usb_role=0 >/dev/null; sleep 3
look; sysctl -n debug.baldur_depth
[ "$2" = battery ] && sysctl debug.baldur_on_battery=$(($1 + 30 < 1200 ? $1 + 30 : 1200))
sysctl debug.baldur_sleep_after=10; press "dark by the power key"; from=$(date +%s); looked=$from
count() { sysctl -n debug.baldur_sleeps | sed 's/ .*//'; }; enough=$(($(count) + ${5:-0}))
while now=$(date +%s); [ $((now - from)) -lt "$1" ] && { [ "${5:-0}" = 0 ] || [ "$(count)" -lt $enough ]; }; do [ $((now - looked)) -lt 300 ] || { look; looked=$now; }; sleep 1; done
sysctl debug.baldur_sleep_after=0 >/dev/null
look; sysctl -n debug.baldur_depth
press lit; sleep 4; sysctl debug.baldur_sleep_after=0; [ "$2" = battery ] && sysctl debug.baldur_on_battery=0
look; sysctl debug.baldur_usb_role=$before
ping -c 3 -t 6 "$(route -n get default | awk '/gateway/{print $2}')" | tail -2 | head -1; uptime; say "over"
IN
;;
result) perl -e 'alarm 25; exec @ARGV' tools/live/tablet.sh 'cat ~/.y700/dailysleep.txt';;
*) sed -n 2,12p "$0"; exit 2;;
esac
