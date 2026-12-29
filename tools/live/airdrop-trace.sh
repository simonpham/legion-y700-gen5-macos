#!/bin/bash
# tools/live/airdrop-trace.sh OUT [SWITCH=VALUE...]   what AirDrop's radio does on the tablet, line by line, while both sides look for each other and ping
# Needs an image with debug.baldur_awdl_trace (core/0011). Both sides open the share window (nothing is sent); after 6 s 100 pings each way in 20 s.
# SWITCH: awdl_slots, awdl_early, awdl_resend, ... for this run; put back at the end. OUT gets the trace, OUT.mac and OUT.tablet the pings, the summary is printed.
cd "$(dirname "$0")/../.." || exit 1
T=tools/live/tablet.sh; out=$1; shift; [ -n "$out" ] || { sed -n 2,5p "$0"; exit 1; }
tmp=$(mktemp -d /tmp/airdrop-trace.XXXXXX); back="debug.baldur_awdl_trace=0"
for s in "$@"; do back="$back debug.baldur_${s%%=*}=$($T "sysctl -n debug.baldur_${s%%=*}")"; done
trap '$T "sysctl $back >/dev/null; rm -f /tmp/airdrop-trace.*"; rm -r "$tmp"; rm -f /tmp/airdrop-trace.txt' EXIT
cat > "$tmp/share.js" <<'JS'
ObjC.import("AppKit"); var app=$.NSApplication.sharedApplication; app.setActivationPolicy(0);
$.NSString.alloc.initWithUTF8String("test").writeToFileAtomicallyEncodingError("/tmp/airdrop-trace.txt", true, 4, null);
$.NSSharingService.sharingServiceNamed($.NSSharingServiceNameSendViaAirDrop).performWithItems($.NSArray.arrayWithObject($.NSURL.fileURLWithPath("/tmp/airdrop-trace.txt")));
app.activateIgnoringOtherApps(true); $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(33));
JS
$T 'cat > /tmp/airdrop-trace.js' < "$tmp/share.js"
$T "sysctl debug.baldur_awdl_trace=1 $(for s in "$@"; do printf 'debug.baldur_%s ' "$s"; done) >/dev/null"
v6='ifconfig awdl0 | sed -n "s/.*inet6 \(fe80:[0-9a-f:]*\)%.*/\1/p" | head -1'
count='netstat -s -p icmp6 | awk "/Output histogram/{o=1} /Input histogram/{o=0;i=1} /echo reply: /{if(o) s=\$3; else if(i) r=\$3} /echo: /{if(i&&!o) h=\$2} END{print h+0,s+0,r+0}"; netstat -I awdl0 -bdn | awk "NR==2{print \$5,\$8}"'
osascript -l JavaScript "$tmp/share.js" >/dev/null 2>&1 & $T 'osascript -l JavaScript /tmp/airdrop-trace.js >/dev/null 2>&1' & sleep 7
tab=$($T "$v6"); mac=$(eval "$v6"); m0=$(eval "$count" | tr '\n' ' '); t0=$($T "$count" | tr '\n' ' ')
ping6 -c 100 -i 0.2 -I awdl0 "$tab%awdl0" > "$tmp/m" 2>/dev/null & $T "ping6 -c 100 -i 0.2 -I awdl0 $mac%awdl0 2>/dev/null" > "$tmp/t" & sleep 23
pkill -INT -x ping6; $T 'pkill -INT -x ping6'; m1=$(eval "$count" | tr '\n' ' '); t1=$($T "$count" | tr '\n' ' ')
$T 'sysctl -n debug.baldur_awdl_log' > "$out"; wait
cp "$tmp/m" "$out.mac"; cp "$tmp/t" "$out.tablet"      # every ping with its number
echo "$*"
echo "$m0 $m1 $t0 $t1" | awk '{printf "  this Mac: out %d packets, in %d; heard %d requests, %d answers | the tablet: out %d, in %d; heard %d requests, %d answers\n",$10-$5,$9-$4,$6-$1,$8-$3,$20-$15,$19-$14,$16-$11,$18-$13}'
for f in m t; do awk -v who="$([ $f = m ] && echo "this Mac's" || echo "the tablet's")" '/time=/{split($0,a,"time="); split(a[2],b," "); t[n++]=b[1]+0} /packets transmitted/{x=$1} END{for(i=0;i<n;i++) for(j=i+1;j<n;j++) if(t[j]<t[i]){k=t[i];t[i]=t[j];t[j]=k} printf "  %s pings: %d of %d back, half within %d ms\n",who,n,x,t[int(n/2)]}' "$tmp/$f"; done
