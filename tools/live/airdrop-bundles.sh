#!/bin/bash
# tools/live/airdrop-bundles.sh OUT AT_ONCE "BYTES BYTES..." [SWITCH=VALUE...]   echo requests from the tablet in groups of AT_ONCE over AirDrop's radio (awdl0): how
# many come back, and in OUT the driver's record: how long each frame was and whether it was answered. Both sides open the share window for it, nothing is sent.
# BYTES: a request's own data; a frame of N of them has 26 + N * (78 + BYTES) bytes.
cd "$(dirname "$0")/../.." || exit 1
T=tools/live/tablet.sh; out=$1; once=$2; sizes=$3; shift 3 || { sed -n 2,5p "$0"; exit 1; }
tmp=$(mktemp -d /tmp/airdrop-bundles.XXXXXX); back="debug.baldur_awdl_trace=0"
for s in "$@"; do back="$back debug.baldur_${s%%=*}=$($T "sysctl -n debug.baldur_${s%%=*}")"; done
trap '$T "sysctl $back >/dev/null; rm -f /tmp/airdrop-bundles.*"; rm -r "$tmp"; rm -f /tmp/airdrop-bundles.txt' EXIT
cat > "$tmp/share.js" <<'JS'
ObjC.import("AppKit"); var app=$.NSApplication.sharedApplication; app.setActivationPolicy(0);
$.NSString.alloc.initWithUTF8String("test").writeToFileAtomicallyEncodingError("/tmp/airdrop-bundles.txt", true, 4, null);
$.NSSharingService.sharingServiceNamed($.NSSharingServiceNameSendViaAirDrop).performWithItems($.NSArray.arrayWithObject($.NSURL.fileURLWithPath("/tmp/airdrop-bundles.txt")));
app.activateIgnoringOtherApps(true); $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(26));
JS
$T 'cat > /tmp/airdrop-bundles.js' < "$tmp/share.js"
[ "$($T 'shasum ~/.y700/pingpairs 2>/dev/null' | cut -c1-40)" = "$(shasum tools/pingpairs/pingpairs | cut -c1-40)" ] || $T 'cat > ~/.y700/pingpairs && chmod +x ~/.y700/pingpairs' < tools/pingpairs/pingpairs
osascript -l JavaScript "$tmp/share.js" >/dev/null 2>&1 & $T 'osascript -l JavaScript /tmp/airdrop-bundles.js >/dev/null 2>&1' & sleep 7
mac=$(ifconfig awdl0 | sed -n 's/.*inet6 \(fe80:[0-9a-f:]*\)%.*/\1/p' | head -1)
n=$(set -- $sizes; echo $#); rounds=$((14000 / (150 * n)))
$T "sysctl debug.baldur_awdl_trace=1 $(for s in "$@"; do printf 'debug.baldur_%s ' "$s"; done) >/dev/null; ~/.y700/pingpairs awdl0 $mac $once $rounds 150 $sizes; sysctl -n debug.baldur_awdl_log > /tmp/airdrop-bundles.log; cat /tmp/airdrop-bundles.log >&2" 2> "$out"
wait
python3 -I - "$out" <<'PY'
import collections,re,sys
open_, seen = {}, collections.defaultdict(collections.Counter)
for l in open(sys.argv[1], errors='replace'):
    if m := re.search(r'data out (\d+), (\d+) bytes, slot \S+?, packets (\d+)', l): last = open_.setdefault(int(m[1]), (int(m[2]), int(m[3])))
    elif m := re.search(r'data out (\d+): (.*)', l):
        if (o := open_.pop(int(m[1]), None)): seen[o][m[2].strip()] += 1
for o in sorted(seen): print(f'  {o[0]:5} bytes, {o[1]} packets:', ', '.join(f'{k} {v}' for k, v in seen[o].most_common()))
PY
