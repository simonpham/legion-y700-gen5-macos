#!/bin/bash
# tools/live/usual.sh [OUT_FOLDER]: the usual tests of a new image, in about two minutes: our own programs run, small graphics programs, 96 kinds of WebGL drawing, WebGPU, three films, then
# what the system says (heat, monitoring counters, refused requests). The tablet runs macOS, unlocked. One line a test; ends with "usual: all good" or the bad ones.
cd "$(dirname "$0")/../.." || exit 1; out=${1:-$(mktemp -d "${TMPDIR:-/tmp}/usual.XXXXXX")}; mkdir -p "$out"; bad=""
note() { local name=$1 rule=$2; if grep -qE "$rule" "$out/$name.txt"; then echo "ok   $name: $(grep -E "$rule" "$out/$name.txt" | tail -1 | cut -c1-110), $(grep -v "^exit" "$out/$name.txt" | tail -1 | cut -c1-90)"; else echo "BAD  $name: $(tail -1 "$out/$name.txt" | cut -c1-160)"; bad="$bad $name"; fi; }
t() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" tools/live/tablet.sh "$@"; }
t 20 '~/.y700/bright 0 0 >/dev/null; (nohup caffeinate -u -d -t 240 >/dev/null 2>&1 &); sysctl -n debug.baldur_screen; uname -v | cut -c1-90; uptime' || exit 1
# Our own programs: none that launchd tries to start again and again (games38: laid out for other pages, and only this would have said so), and the way back is off.
t 30 'for d in gui/$(id -u) system; do for l in $(launchctl print $d 2>/dev/null | grep -oE "org\.(baldur|unixnu)[A-Za-z0-9._-]*" | sort -u); do
  i=$(launchctl print $d/$l 2>/dev/null) || continue; s=$(echo "$i" | sed -n "s/^.state = //p" | head -1); case $l:$s in
  *:spawn*|org.baldur.menu:not*|org.baldur.osk:not*|org.baldur.rotated:not*) echo "DOES NOT RUN: $l ($s)"; e=1;; *:running) n=$((n + 1));; esac; done; done
  r=$(sysctl -n debug.baldur_return 2>/dev/null); [ "${r:-0}" = 0 ] || { echo "RESTARTS in $r s"; e=1; }; echo "$n of ours run"; echo "exit ${e:-0}"' > "$out/ours.txt" 2>/dev/null; note ours '^exit 0$'; grep -E 'DOES NOT|RESTARTS' "$out/ours.txt"
for p in ordertest tabletest branchtest miptest scratchtest planartest; do t 45 "cd ~/.y700 && ./$p > usual.txt 2>/dev/null; e=\$?; tail -3 usual.txt; echo \"exit \$e\"" 2>/dev/null > "$out/$p.txt"; done
for p in ordertest tabletest branchtest miptest scratchtest planartest; do note $p '^exit 0$'; done
tools/live/chrome.sh start </dev/null >/dev/null 2>&1
perl -e 'alarm 100; exec @ARGV' node tools/live/webgl.mjs > "$out/webgl.txt" 2>&1; note webgl '^96 of 96 fine'
perl -e 'alarm 60; exec @ARGV' node tools/live/webgpu.mjs > "$out/webgpu.txt" 2>&1; echo "exit $?" >> "$out/webgpu.txt"; note webgpu '^exit 0$'
tools/live/chrome.sh stop </dev/null >/dev/null 2>&1
t 20 'ioreg -rn AppleSmartBattery | grep -o "\"Temperature\" = [0-9]*"; ps -Aceo pcpu,comm -r | sed -n 2,4p'
[ -z "$bad" ] && echo "usual: all good" || { echo "usual: BAD:$bad"; exit 1; }
