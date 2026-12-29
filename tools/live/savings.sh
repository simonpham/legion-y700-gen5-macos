#!/bin/bash
# tools/live/savings.sh [show | off | on | off NAME... | on NAME...]: the savings that were on for the first time with a film when the tablet went
# down (backlog item 47, log 27), switched while macOS runs. off: as in the runs with working films. on: as every day.
# Only those that do something on a lit screen. The flash link's rest and the compressed pictures have no live switch: image film3 has them off.
# Each change leaves a line "BALDUR Switch:" in the kernel's log. Prints what the tablet answers, never what was only asked for.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
what=${1:-show}; [ $# -gt 0 ] && shift
value() {                       # NAME on|off
    case "$1 $2" in
        "mem on") echo 2;; "mem off") echo 0;;
        "cpuidle on") echo 3;; "cpuidle off") echo 1;;
        "wifi_link on") echo 2;; "wifi_link off") echo 0;;
        *) echo "savings.sh: no such saving: $1 (mem, cpuidle, wifi_link)" >&2; return 1;;
    esac
}
all="mem cpuidle wifi_link"; names="${*:-$all}"
case "$what" in
    show) command="";;
    on|off) command=""; for n in $names; do v=$(value "$n" "$what"); command="$command sysctl debug.baldur_$n=$v >/dev/null || exit 1;"; done;;
    *) sed -n '2,5p' "$0"; exit 2;;
esac
for n in $all; do command="$command printf '%s ' $n; sysctl -n debug.baldur_$n;"; done
[ -z "${DRY:-}" ] || { echo "$command"; exit 0; }
exec "$here/tablet.sh" "$command"
