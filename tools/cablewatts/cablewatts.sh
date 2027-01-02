#!/bin/bash
# tools/cablewatts/cablewatts.sh ports | watch SECONDS FILE | curve FILE [FROM TO] | asleep FILE...
# What the tablet takes out of the USB cable, by this Mac's own sensor chip, ten times a second. It goes on counting while the tablet sleeps and nothing on it can
# measure. Only true for the tablet's whole draw when its battery is full and it does not charge.
#   ports    what each of this Mac's USB-C ports gives away now, to find the tablet's
#   watch    the power (mW) and current (mA) of port $PORT (3) into FILE
#   curve    FILE in few lines (curve.py)
#   asleep   what it took while it slept, a line a file, to compare
here=$(cd "$(dirname "$0")" && pwd); smc=${TMPDIR:-/tmp}/cablewatts-smc
[ "$smc" -nt "$here/smc.c" ] || xcrun clang -O2 -Wall -Wextra -framework IOKit -o "$smc" "$here/smc.c" || exit 1
case ${1:-} in
ports) for p in 1 2 3 4; do v=$("$smc" watch 0.3 AP${p}P AP${p}V 2>/dev/null | tail -1 | cut -d' ' -f2-); case $v in ''|-1*) ;; *) echo "port $p: $v  (mW, mV)";; esac; done;;
watch) [ $# = 3 ] || { sed -n 2,4p "$0"; exit 2; }; exec "$smc" watch "$2" "AP${PORT:-3}P" "AP${PORT:-3}I" > "$3";;
asleep) exec python3 -I "$here/curve.py" "$@";;
curve) shift; exec python3 -I "$here/curve.py" "$@";;
*) sed -n 2,9p "$0"; exit 2;;
esac
