#!/bin/bash
# The folder of the receipts: an empty one gets a file, because Apple's installer cannot bring a package into it otherwise; one with receipts is left alone.
. "$(dirname "$0")/tune_stand.sh"
r=$tmp/db/receipts
start() { P=$tmp sh "$tmp/tune.sh"; }
expect() { [ "$(ls -A "$r" | tr '\n' ' ')" = "$1" ] || { echo "FAIL: $2: \"$(ls -A "$r" | tr '\n' ' ')\""; exit 1; }; }
mkdir -p "$r"; start; expect ".keep " "an empty folder"
start; expect ".keep " "a second start"
rm "$r/.keep"; touch "$r/com.example.game.plist"; start; expect "com.example.game.plist " "a folder with a receipt"
echo "tune.sh, the receipts' folder: ok"
