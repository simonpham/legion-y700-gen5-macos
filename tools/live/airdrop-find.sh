#!/bin/bash
# tools/live/airdrop-find.sh from-tablet|from-mac [SECONDS [SLOTS RESEND]]   does the sender find the other device, and after how long?
# SLOTS and RESEND set debug.baldur_awdl_slots and debug.baldur_awdl_resend on the tablet first (they stay).
# Opens AirDrop's share window with a test file on the sender (nothing is sent: nobody picks a receiver), waits, closes it, and reads macOS's own log:
# the first Bluetooth wake-up, the first device on AirDrop's radio, devices that sharingd threw away and why, and what the window offered in the end.
cd "$(dirname "$0")/../.." || exit 1
who=${1:?from-tablet or from-mac}; s=${2:-20}
[ $# -lt 4 ] || { tools/live/tablet.sh "sysctl debug.baldur_awdl_slots=$3 debug.baldur_awdl_resend=$4" >/dev/null || exit 1; echo "== slots $3, resend $4, $who, $(date +%T)"; }
js='ObjC.import("AppKit"); var app=$.NSApplication.sharedApplication; app.setActivationPolicy(0);
var v=$.NSSharingService.sharingServiceNamed($.NSSharingServiceNameSendViaAirDrop); v.performWithItems($.NSArray.arrayWithObject($.NSURL.fileURLWithPath(F)));
app.activateIgnoringOtherApps(true); $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(S));'
run="f=\$(mktemp /tmp/airdrop-test.XXXXXX); echo test > \$f; cat > \$f.js; perl -e 'alarm shift; exec @ARGV' $((s+8)) osascript -l JavaScript \$f.js >/dev/null 2>&1; rm -f \$f \$f.js; sleep 1
/usr/bin/log show --last $((s+4))s --style compact --info --debug --predicate 'process == \"sharingd\" OR (process == \"bluetoothd\" AND eventMessage CONTAINS \"4c 00 05\")' 2>/dev/null"
code=$(printf '%s' "$js" | sed "s#(F)#(ObjC.unwrap(\$.NSProcessInfo.processInfo.arguments.lastObject).replace(/.js\$/,\"\"))#; s#(S)#($s)#")
if [ "$who" = from-tablet ]; then log=$(printf '%s' "$code" | tools/live/tablet.sh "$run"); else log=$(printf '%s' "$code" | bash -c "$run"); fi
[ -z "${KEEP:-}" ] || printf "%s\n" "$log" > "$KEEP"
printf '%s\n' "$log" | python3 -I -c '
import re,sys
t0=None; drop={}; add=[]; app=[]; peers=[]; ask=[]; late=0; got=[]
def t(l): h,m,s=l[11:23].split(":"); return int(h)*3600+int(m)*60+float(s)
for l in sys.stdin:
    if not re.match(r"\d{4}-",l): continue
    if "Starting Type 5" in l and t0 is None: t0=t(l)
    if t0 is None: continue
    if "browse_result_changed: ((null) ->" in l and "awdl0" in l: add.append(t(l)-t0)
    if "browse_result_added" in l and "AirDrop" in l: app.append(t(l)-t0)
    if "Sending DISCOVER request" in l: ask.append(t(l)-t0)
    if "DISCOVER request timeout" in l: late+=1
    if re.search(r"DISCOVER (response|request succ|reply)|Received DISCOVER|event: flow:finish_connect|tls:start|flow:finish_transport",l): got.append(t(l)-t0)
    m=re.search(r"\] (Dropping [^<]*|dropping endpoint - )(?:<private>)?(.*)",l)
    if m: k=(m[1]+m[2]).strip()[:140]; drop[k]=drop.get(k,0)+1
    m=re.search(r"totalPeersDiscovered\" : (\d+).*?firstDiscoveryMs\" : ([\d.]+)",l)
    if m: peers.append((int(m[1]),float(m[2])/1000))
if t0 is None: print("the share window did not start AirDrop"); sys.exit(1)
f=lambda v: ", ".join("%.1f s"%x for x in v[:6]) or "none"
print("devices on the radio (awdl0) after:",f(add)); print("devices through Rapport after:",f(app))
for k,n in drop.items(): print(" thrown away %d times: %s"%(n,k))
print("asked: %d times (first after %s), no answer in time: %d; a connection stood after: %s"%(len(ask),f(ask[:1]),late,f(got)))
print("offered to the window:",", ".join("%d, the first after %.1f s"%p for p in peers) or "no report")'
