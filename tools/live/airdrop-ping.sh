#!/bin/bash
# tools/live/airdrop-ping.sh "SLOTS RESEND"...   how many small packets get through between this Mac and the tablet over AirDrop's radio (awdl0)
# For each pair of switches both sides open AirDrop's share window (nothing is sent), so that both radios are in AirDrop's rhythm; after 6 s this Mac
# sends 100 pings, one every 0.2 s, and the tablet 100 to this Mac at the same time. The switches are put back at the end.
# "way": where they were lost, by each side's own counters of requests heard, answers sent and answers heard (netstat, no root needed).
cd "$(dirname "$0")/../.." || exit 1
T=tools/live/tablet.sh; tmp=$(mktemp -d /tmp/airdrop-ping.XXXXXX)
was=$($T 'sysctl -n debug.baldur_awdl_slots debug.baldur_awdl_resend' | tr '\n' ' ')
set_() { $T "sysctl debug.baldur_awdl_slots=$1 debug.baldur_awdl_resend=$2 >/dev/null"; }
trap 'set_ $was; rm -r "$tmp"' EXIT
cat > "$tmp/share.js" <<'JS'
ObjC.import("AppKit"); var app=$.NSApplication.sharedApplication; app.setActivationPolicy(0);
$.NSString.alloc.initWithUTF8String("test").writeToFileAtomicallyEncodingError("/tmp/airdrop-ping-test.txt", true, 4, null);
$.NSSharingService.sharingServiceNamed($.NSSharingServiceNameSendViaAirDrop).performWithItems($.NSArray.arrayWithObject($.NSURL.fileURLWithPath("/tmp/airdrop-ping-test.txt")));
app.activateIgnoringOtherApps(true); $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(33));
JS
$T 'cat > /tmp/airdrop-ping.js' < "$tmp/share.js"
v6='ifconfig awdl0 | sed -n "s/.*inet6 \(fe80:[0-9a-f:]*\)%.*/\1/p" | head -1'
# requests heard, answers sent, answers heard; all of ICMPv6, and on a quiet machine nobody else pings over it
seen='netstat -s -p icmp6 | awk "/Output histogram/{o=1} /Input histogram/{o=0;i=1} /echo reply: /{if(o) s=\$3; else if(i) r=\$3} /echo: /{if(i&&!o) h=\$2} END{print h+0,s+0,r+0}"'
sum='awk "/time=/{split(\$0,a,\"time=\"); split(a[2],b,\" \"); t[n++]=b[1]+0} /packets transmitted/{x=\$1} END{for(i=0;i<n;i++) for(j=i+1;j<n;j++) if(t[j]<t[i]){k=t[i];t[i]=t[j];t[j]=k} printf \"%d of %d back, half within %d ms, 9 of 10 within %d ms\", n, x, t[int(n/2)], t[int(n*0.9)]}"'
for pair in "$@"; do
    read -r a b <<< "$pair"; set_ "$a" "$b"
    osascript -l JavaScript "$tmp/share.js" >/dev/null 2>&1 & $T 'osascript -l JavaScript /tmp/airdrop-ping.js >/dev/null 2>&1' & sleep 7
    tab=$($T "$v6"); mac=$(eval "$v6")
    m0=$(eval "$seen"); t0=$($T "$seen")
    ping6 -c 100 -i 0.2 -I awdl0 "$tab%awdl0" 2>/dev/null | eval "$sum" > "$tmp/m" & $T "ping6 -c 100 -i 0.2 -I awdl0 $mac%awdl0 2>/dev/null | $sum" > "$tmp/t" & sleep 24
    pkill -INT -x ping6; $T 'pkill -INT -x ping6' ; wait
    echo "slots $a resend $b: this Mac asks: $(cat "$tmp/m"); the tablet asks: $(cat "$tmp/t")"
    m1=$(eval "$seen"); t1=$($T "$seen")
    echo "$m0 $m1 $t0 $t1" | awk '{printf "  way: this Mac heard %d requests, answered %d, heard %d answers; the tablet heard %d requests, answered %d, heard %d answers\n",$4-$1,$5-$2,$6-$3,$10-$7,$11-$8,$12-$9}'
    sleep 3
done
$T 'rm -f /tmp/airdrop-ping.js /tmp/airdrop-ping-test.txt'; rm -f /tmp/airdrop-ping-test.txt
