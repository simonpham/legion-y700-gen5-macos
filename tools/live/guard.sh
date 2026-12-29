#!/bin/bash
# tools/live/guard.sh [SECONDS]   for tests nobody watches: the tablet's macOS restarts, into Android, when for so long (90 s) neither the router nor
# the computer at the USB cable (cable.sh) can be reached, or it has no desktop (no window server that stays, BACKLOG 57). The restart is asked of the desktop first; without one it takes "sudo -n shutdown -r now",
# which works only when the owner has allowed exactly that command (START-HERE.md, "Restart without a desktop").
# A sleep of the tablet starts the count anew: Wi-Fi is gone meanwhile and needs its time afterwards. Test: tools/live/tests/guard.sh
cd "$(dirname "$0")/../.." || exit 1
perl -e 'alarm 25; exec @ARGV' tools/live/tablet.sh "cat > ~/.y700/guard.sh.run; pkill -f guard.sh.run; (nohup bash ~/.y700/guard.sh.run ${1:-90} >/dev/null 2>&1 &); sleep 1; pgrep -fl guard.sh.run | cut -c1-80; sudo -n -l /sbin/shutdown -r now >/dev/null 2>&1 || echo 'without a desktop it cannot restart: not allowed yet'" <<'IN'
router=$(route -n get default | awk '/gateway/{print $2}'); bad=0; dark=0; seen=; last=$(date +%s)
while :; do
    t=$(date +%s); [ $((t - last)) -le 30 ] || { echo "$(date) slept $((t - last)) s, counting anew" >> ~/.y700/guard.log; bad=0; dark=0; seen=; }; last=$t
    case $(sysctl -n debug.baldur_usb_link 2>/dev/null) in "in use, network up"*) cable=1;; *) cable=;; esac
    if [ -n "$cable" ] || ping -c 1 -t 3 "$router" >/dev/null 2>&1; then bad=0; else bad=$((bad + 5)); fi
    now=$(pgrep -x WindowServer | head -1)                          # the same one as at the last look, or it does not count
    if [ -n "$now" ] && [ "$now" = "$seen" ]; then dark=0; else dark=$((dark + 5)); fi; seen=$now
    if [ $bad -ge "$1" ] || [ $dark -ge "$1" ]; then echo "$(date) no router and no cable for $bad s, no desktop for $dark s" >> ~/.y700/guard.log; sync
        osascript -e 'with timeout of 20 seconds' -e 'tell application "System Events" to restart' -e 'end timeout' >> ~/.y700/guard.log 2>&1 ||
            sudo -n /sbin/shutdown -r now >> ~/.y700/guard.log 2>&1
        bad=0; dark=0; sleep 60; fi
    sleep 5
done
IN
