#!/bin/bash
# tools/live/airdrop-watch.sh to-tablet|from-tablet SECONDS OUT [SWITCH=VALUE...]   airdrop-speed.sh with the driver's own record of the radio beside it (OUT, for
# tools/live/airdrop-trace.py)
cd "$(dirname "$0")/../.." || exit 1
way=$1; secs=$2; out=$3; shift 3
tools/live/tablet.sh 'sysctl debug.baldur_awdl_trace=1 >/dev/null'
bash tools/live/airdrop-speed.sh "$way" "$secs" "$@"
tools/live/tablet.sh 'sysctl -n debug.baldur_awdl_log; sysctl debug.baldur_awdl_trace=0 >/dev/null' > "$out"
wc -l < "$out"
