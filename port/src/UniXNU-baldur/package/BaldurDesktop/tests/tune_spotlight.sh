#!/bin/bash
# Spotlight's index: off without the boot word; with it switched on once, for the volume with the owner's files, and left alone from then on.
. "$(dirname "$0")/tune_stand.sh"
start() { rm -f "$tmp/mdutil"; P=$tmp sh "$tmp/tune.sh"; asked=$(cat "$tmp/mdutil" 2>/dev/null || true); }
expect() { [ "$asked" = "$1" ] || { echo "FAIL: $2: \"$asked\""; exit 1; }; }
start; expect "-a -i off" "without the word"
echo '"boot-args" = "baldur-bell=1 baldur-spotlight=1 baldur-sleep=3"' > "$tmp/chosen"
touch "$tmp/mdutil-fails"; start; expect "-i on /System/Volumes/Data" "the first start with it"
rm "$tmp/mdutil-fails"; start; expect "-i on /System/Volumes/Data" "macOS had refused: asked again"
start; expect "" "a later start undoes what the owner has chosen"
rm "$tmp/chosen"; start; expect "-a -i off" "back without the word"
echo '"boot-args" = "baldur-spotlight=1"' > "$tmp/chosen"; start; expect "-i on /System/Volumes/Data" "and with it once more"
echo "tune.sh, Spotlight's index: ok"
