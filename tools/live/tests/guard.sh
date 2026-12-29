#!/bin/bash
# tools/live/tests/guard.sh: the guard's loop (tools/live/guard.sh) with a made-up clock and made-up ping, pgrep and osascript. Says when it restarts.
cd "$(dirname "$0")" || exit 1
w=$(mktemp -d "${TMPDIR:-/tmp}/guard.XXXXXX"); trap 'rm -rf "$w"' EXIT; mkdir -p "$w/bin" "$w/home/.y700"
sed -n "/<<'IN'/,/^IN\$/p" ../guard.sh | sed '1d;$d' > "$w/loop"; [ -s "$w/loop" ] || { echo "no loop found"; exit 1; }
f() { printf '#!/bin/bash\n%s\n' "$2" > "$w/bin/$1"; chmod +x "$w/bin/$1"; }
f route 'echo "gateway: 10.0.0.1"'
f date '[ "$1" = +%s ] && cat "$W/clock" || echo then'
f pgrep '[ -e "$W/nodesk" ] || echo 77'
f ping '[ "$(cat "$W/net")" = up ] && exit 0; echo $(($(cat "$W/clock") + 3)) > "$W/clock"; exit 1'
f sysctl 'cat "$W/cable" 2>/dev/null'
f osascript 'echo restart at $(cat "$W/clock") >> "$W/events"'
# every sleep of the loop: the clock goes on, then what the case wants happens; the case ends with exit
f sleep 'n=$(($(cat "$W/n") + 1)); echo $n > "$W/n"; echo $(($(cat "$W/clock") + $1)) > "$W/clock"; . "$W/case"; [ $n -lt 200 ] || kill -9 $PPID'
bad=0
try() { # name, wanted ("restart" or "none"), what happens at step n
    echo 1000 > "$w/clock"; echo 0 > "$w/n"; echo up > "$w/net"; rm -f "$w/events" "$w/nodesk" "$w/cable"; printf '%s\n' "$3" > "$w/case"
    W=$w HOME=$w/home PATH=$w/bin:/usr/bin:/bin bash "$w/loop" 180 >/dev/null 2>&1
    got=none; [ -s "$w/events" ] && got=restart
    [ $got = "$2" ] && echo "ok   $1" || { echo "BAD  $1: $got instead of $2 ($(head -1 "$w/events" 2>/dev/null))"; bad=1; }
} 2>/dev/null
try "all is well" none ':'
try "the network goes for good" restart '[ $n = 5 ] && echo down > "$W/net"'
try "the network is gone for a minute" none '[ $n = 5 ] && echo down > "$W/net"; [ $n = 12 ] && echo up > "$W/net"'
try "the desktop goes for good" restart '[ $n = 5 ] && touch "$W/nodesk"'
try "sleeps of 90 s, awake for 30 s each time without a network" none '[ $n = 5 ] && echo down > "$W/net"; [ $((n % 4)) = 0 ] && echo $(($(cat "$W/clock") + 90)) > "$W/clock"; [ $n = 60 ] && echo up > "$W/net"'
try "one sleep, and the network never comes back" restart '[ $n = 5 ] && { echo down > "$W/net"; echo $(($(cat "$W/clock") + 600)) > "$W/clock"; }'
try "no Wi-Fi for good, but the cable" none '[ $n = 5 ] && { echo down > "$W/net"; echo "in use, network up, log closed; 9 interrupts" > "$W/cable"; }'
try "no Wi-Fi, and the computer at the cable has not taken it" restart '[ $n = 5 ] && { echo down > "$W/net"; echo "seen by a computer, network down, log closed" > "$W/cable"; }'
try "no Wi-Fi, and then the cable goes too" restart '[ $n = 5 ] && { echo down > "$W/net"; echo "in use, network up" > "$W/cable"; }; [ $n = 60 ] && echo "not a device now" > "$W/cable"'
exit $bad
