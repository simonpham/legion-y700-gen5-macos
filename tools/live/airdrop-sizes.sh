#!/bin/bash
# tools/live/airdrop-sizes.sh from-tablet|from-mac "BYTES BYTES..." [SWITCH=VALUE...]   which packet sizes get through over AirDrop's radio (awdl0)
# Both sides open the share window (nothing is sent); pings of every size take turns for 26 s. BYTES: the ping's own data; on the air it is 88 more.
cd "$(dirname "$0")/../.." || exit 1
T=tools/live/tablet.sh; way=$1; sizes=$2; shift 2 || { sed -n 2,4p "$0"; exit 1; }
tmp=$(mktemp -d /tmp/airdrop-sizes.XXXXXX); back=
for s in "$@"; do back="$back debug.baldur_${s%%=*}=$($T "sysctl -n debug.baldur_${s%%=*}")"; done
trap '$T "${back:+sysctl $back >/dev/null;} rm -f /tmp/airdrop-sizes.*"; rm -r "$tmp"; rm -f /tmp/airdrop-sizes.txt' EXIT
cat > "$tmp/share.js" <<'JS'
ObjC.import("AppKit"); var app=$.NSApplication.sharedApplication; app.setActivationPolicy(0);
$.NSString.alloc.initWithUTF8String("test").writeToFileAtomicallyEncodingError("/tmp/airdrop-sizes.txt", true, 4, null);
$.NSSharingService.sharingServiceNamed($.NSSharingServiceNameSendViaAirDrop).performWithItems($.NSArray.arrayWithObject($.NSURL.fileURLWithPath("/tmp/airdrop-sizes.txt")));
app.activateIgnoringOtherApps(true); $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(36));
JS
$T 'cat > /tmp/airdrop-sizes.js' < "$tmp/share.js"
[ $# -gt 0 ] && $T "sysctl $(for s in "$@"; do printf 'debug.baldur_%s ' "$s"; done) >/dev/null"
v6='ifconfig awdl0 | sed -n "s/.*inet6 \(fe80:[0-9a-f:]*\)%.*/\1/p" | head -1'
osascript -l JavaScript "$tmp/share.js" >/dev/null 2>&1 & $T 'osascript -l JavaScript /tmp/airdrop-sizes.js >/dev/null 2>&1' & sleep 7
tab=$($T "$v6"); mac=$(eval "$v6")
# one after the other, 0.25 s apart; every size once a round
run='d=$(mktemp -d /tmp/airdrop-sizes.XXXXXX); n=0; for b in $S; do n=$((n+1)); (sleep $(echo "$n * 0.25" | bc); ping6 -s $b -c 12 -i 2.1 -I awdl0 "$TO%awdl0" > $d/$b 2>/dev/null) & done; sleep 28; pkill -INT -x ping6; sleep 1
for b in $S; do awk -v b=$b "/time=/{n++} /packets transmitted/{x=\$1} END{printf \"  %5d bytes: %2d of %2d back\n\", b, n, x}" $d/$b; done; rm -r $d'
echo "$way $*"
if [ "$way" = from-tablet ]; then $T "S='$sizes' TO='$mac' bash -s" <<< "$run"; else S=$sizes TO=$tab bash -c "$run"; fi
