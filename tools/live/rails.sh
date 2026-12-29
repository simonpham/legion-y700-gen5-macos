#!/bin/bash
# tools/live/rails.sh SECONDS "NAME: BENCH COMMAND; BENCH COMMAND" ...   the power of each measured supply (mW) during each step, by the power chips' own meter.
# Needs a test image (baldur-powerlab=1). An empty command list only measures.
cd "$(dirname "$0")/../.." || exit 1
s=$1; shift
{ echo "B() { sysctl -w \"debug.baldur_powerlab=\$1\" >/dev/null; sysctl -n debug.baldur_powerlab; }; B 'meter on' >/dev/null; sleep 1"
for step in "$@"; do
    name=${step%%:*}; list=${step#*:}
    while [ -n "$list" ]; do one=${list%%;*}; one=$(echo $one); [ -n "$one" ] && case $one in \!*) echo "${one#!}";; *) echo "B '$one' | sed '/^\$/d; s/^/    /'";; esac; [ "$list" = "${list#*;}" ] && break; list=${list#*;}; done
    printf 'sleep 2; B "meter read" >/dev/null; sleep %s; B "meter read" | awk -v n=%q '"'"'$3=="on" {l = l sprintf("  %%s %%5.1f", $2, $5/1000); t += $5/1000} END {printf "%%-34s %%6.1f |%%s\\n", n, t, l}'"'"'\n' "$s" "$name"
done; } | perl -e 'alarm 110; exec @ARGV' tools/live/tablet.sh 'bash -s'
