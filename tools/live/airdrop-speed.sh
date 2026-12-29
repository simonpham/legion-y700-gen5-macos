#!/bin/bash
# tools/live/airdrop-speed.sh to-tablet|from-tablet [SECONDS [SWITCH=VALUE...]]   how fast the other side is found and data runs over AirDrop's connection
# (awdl0), without AirDrop's dialogs: tools/airpipe on both sides. Nothing is kept. SWITCH: awdl_slots, awdl_early, ... for this run, put back at the end.
# KEEP=DIR keeps what both sides said. SERVICE=_y700pipe._tcp: found by a question to everybody instead of the radio's announcements (tools/airpipe).
cd "$(dirname "$0")/../.." || exit 1
T=tools/live/tablet.sh; way=$1; secs=${2:-15}; shift 2 2>/dev/null || shift $#
case $way in to-tablet|from-tablet) ;; *) sed -n 2,4p "$0"; exit 1;; esac
[ tools/airpipe/airpipe -nt tools/airpipe/airpipe.swift ] || swiftc -O -target arm64-apple-macos14 -o tools/airpipe/airpipe tools/airpipe/airpipe.swift || exit 1
[ "$($T 'shasum ~/.y700/airpipe 2>/dev/null' | cut -c1-40)" = "$(shasum tools/airpipe/airpipe | cut -c1-40)" ] || $T 'cat > ~/.y700/airpipe && chmod +x ~/.y700/airpipe' < tools/airpipe/airpipe
tmp=$(mktemp -d /tmp/airdrop-speed.XXXXXX); back=; name=${tmp##*.}
for s in "$@"; do back="$back debug.baldur_${s%%=*}=$($T "sysctl -n debug.baldur_${s%%=*}")"; done
trap '[ -n "$back" ] && $T "sysctl $back >/dev/null"; rm -r "$tmp"' EXIT
[ $# -gt 0 ] && $T "sysctl $(for s in "$@"; do printf 'debug.baldur_%s ' "$s"; done) >/dev/null"
if [ "$way" = to-tablet ]; then $T "~/.y700/airpipe listen $((secs + 3)) $name ${SERVICE:-}" > "$tmp/l" & sleep 1; tools/airpipe/airpipe send "$secs" "$name" ${SERVICE:+"$SERVICE"} > "$tmp/s"
else tools/airpipe/airpipe listen $((secs + 3)) "$name" ${SERVICE:+"$SERVICE"} > "$tmp/l" & sleep 1; $T "~/.y700/airpipe send $secs $name ${SERVICE:-}" > "$tmp/s"; fi
wait
[ -z "${KEEP:-}" ] || { mkdir -p "$KEEP" && cp "$tmp/l" "$KEEP/$name.listen" && cp "$tmp/s" "$KEEP/$name.send"; }
awk -v w="$way" -v x="$*" '/^found/{f=$3} /^connected/&&/more/{c=$3} /^received/{r=$2" MB, "$7" Mbit/s, longest pause "$11" s"} /nothing|failed/{r=r" "$0} END{printf "%s: found after %s s, connected %s s later, %s | %s\n",w,f?f:"-",c?c:"-",r,x}' "$tmp/s" "$tmp/l"
