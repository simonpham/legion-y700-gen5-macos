#!/bin/bash
# round.sh NAME DEMO... (this Mac): draws these demos on the tablet, fetches the pictures and compares them with this Mac's in $GODOT_DIR/shots/mac. At most 100 s: three to six demos.
G=${GODOT_DIR:?the folder with app/, demos/, shots/mac and cmppic}; n=$1; shift; cd "$(dirname "$0")/../.." || exit 1
perl -e 'alarm 100; exec @ARGV' tools/live/tablet.sh "cd ~/.y700/games/godot; rm -rf $n; TRY=${TRY-1} LIMIT=${LIMIT:-60} bash many.sh $n $*; cut -c1-150 $n/results" 2>&1
mkdir -p "$G/shots/$n"; tools/live/tablet.sh "cd ~/.y700/games/godot/$n && tar cf - *.png *.txt 2>/dev/null" | tar xf - -C "$G/shots/$n"
cd "$G/shots" || exit 1; a=(); for d in "$@"; do a+=("mac/$d.png" "$n/$d.png"); done; ../cmppic "../$n.png" "${a[@]}"
