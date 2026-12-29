#!/bin/bash
# tools/live/airdrop.sh SECONDS [ROUNDS]   how long the tablet and this Mac need to find each other over AirDrop's own radio channel, and how long they keep each other.
# Both open Finder's AirDrop window. Then each side asks for AirDrop services on awdl0 only (never the network's), and the tablet pings what it finds.
# Prints times and counts, no names: other people's devices may answer too.
cd "$(dirname "$0")/../.." || exit 1
s=${1:?seconds}; rounds=${2:-1}
stamp='perl -MTime::HiRes=time -ne "BEGIN{\$|=1; \$t=time} printf qq(%.1f %s), time-\$t, \$_"'
count='awk "/ Add /{a++; if(!f) f=\$1; if(!(\$NF in n)){n[\$NF]=1; d++} } / Rmv /{r++} END{printf \"first after %s s, %d devices, appeared %d times, went %d times\\n\", f?f:\"-\", d, a, r}"'
here() { perl -e 'alarm shift; exec @ARGV' "$s" dns-sd -i awdl0 -B _airdrop._tcp local 2>/dev/null | eval "$stamp" | eval "$count"; }
shut='osascript -e "tell application \"Finder\" to close (every window whose name is \"AirDrop\")" >/dev/null 2>&1'
for r in $(seq "$rounds"); do
    open "nwnode://domain-AirDrop"; tools/live/tablet.sh 'open "nwnode://domain-AirDrop"'
    here | sed "s/^/round $r, this Mac finds:    /" &
    tools/live/tablet.sh "perl -e 'alarm shift; exec @ARGV' $s dns-sd -i awdl0 -B _airdrop._tcp local 2>/dev/null | $stamp | $count
        ping6 -c 20 -i 0.5 ff02::1%awdl0 2>/dev/null | awk '/bytes from/{n[\$4]++} /packets transmitted/{l=\$0} END{for(k in n) m++; print \"  ping to all: \" m+0 \" addresses answered (its own is one)\"; print \"  \" l}'" | sed "s/^/round $r, the tablet finds: /"
    wait
    eval "$shut"; tools/live/tablet.sh "$shut"; sleep 20
done
