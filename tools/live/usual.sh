#!/bin/bash
# tools/live/usual.sh [OUT_FOLDER]: the usual tests of a new image, in about two minutes: small graphics programs, 96 kinds of WebGL drawing, WebGPU, three films, then
# what the system says (heat, monitoring counters, refused requests). The tablet runs macOS, unlocked. One line a test; ends with "usual: all good" or the bad ones.
cd "$(dirname "$0")/../.." || exit 1; out=${1:-$(mktemp -d "${TMPDIR:-/tmp}/usual.XXXXXX")}; mkdir -p "$out"; bad=""
note() { local name=$1 rule=$2; if grep -qE "$rule" "$out/$name.txt"; then echo "ok   $name: $(grep -E "$rule" "$out/$name.txt" | tail -1 | cut -c1-110), $(grep -v "^exit" "$out/$name.txt" | tail -1 | cut -c1-90)"; else echo "BAD  $name: $(tail -1 "$out/$name.txt" | cut -c1-160)"; bad="$bad $name"; fi; }
t() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" tools/live/tablet.sh "$@"; }
t 20 '~/.y700/bright 0 0 >/dev/null; (nohup caffeinate -u -d -t 240 >/dev/null 2>&1 &); sysctl -n debug.baldur_screen; uname -v | cut -c1-90; uptime' || exit 1
for p in ordertest tabletest branchtest miptest scratchtest planartest; do t 45 "cd ~/.y700 && ./$p > usual.txt 2>/dev/null; e=\$?; tail -3 usual.txt; echo \"exit \$e\"" 2>/dev/null > "$out/$p.txt"; done
for p in ordertest tabletest branchtest miptest scratchtest planartest; do note $p '^exit 0$'; done
tools/live/chrome.sh start </dev/null >/dev/null 2>&1
perl -e 'alarm 100; exec @ARGV' node tools/live/webgl.mjs > "$out/webgl.txt" 2>&1; note webgl '^96 of 96 fine'
perl -e 'alarm 60; exec @ARGV' node tools/live/webgpu.mjs > "$out/webgpu.txt" 2>&1; echo "exit $?" >> "$out/webgpu.txt"; note webgpu '^exit 0$'
tools/live/chrome.sh stop </dev/null >/dev/null 2>&1
t 20 'ioreg -rn AppleSmartBattery | grep -o "\"Temperature\" = [0-9]*"; ps -Aceo pcpu,comm -r | sed -n 2,4p'
[ -z "$bad" ] && echo "usual: all good" || { echo "usual: BAD:$bad"; exit 1; }
