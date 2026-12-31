#!/bin/bash
# shots.sh ROOT OUT FRAMES DEMO...: runs each demo in a window with a fixed clock and keeps picture number FRAMES (Godot's movie writer). For the Mac and for the tablet.
# ROOT holds app/, demos/ and gets home/ (Godot's settings, kept apart from any other Godot). METHOD=mobile: the plainer renderer. LIMIT=seconds for each demo.
# TRY=1: with the trial driver in ~/.y700/try; its variable must stand right before Godot, because perl and bash drop it. Prints: demo, exit code, seconds, errors.
root=$1 out=$2 frames=$3; shift 3; mkdir -p "$out"; lib=; [ -n "$TRY" ] && lib=$HOME/.y700/trydriver.dylib$ALSO; bundle=$HOME/.y700/try/NMAdrenoMetal.bundle
for d in "$@"; do
  p=$(dirname "$(find "$root/demos/$d" -name project.godot | head -1)"); t=$(mktemp -d "${TMPDIR:-/tmp}/gd.XXXXXX"); mkdir -p "$root/home/$d"; a=$(date +%s)
  HOME="$root/home/$d" TRYDRIVER=$bundle DYLD_INSERT_LIBRARIES=$lib "$root/app/Godot.app/Contents/MacOS/Godot" --path "$p" --rendering-method ${METHOD:-forward_plus} --rendering-driver ${DRIVER:-metal} --audio-driver Dummy \
    --windowed --resolution 1280x720 --position 100,100 --disable-vsync --fixed-fps 30 --write-movie "$t/f.png" --quit-after "$frames" $MORE > "$out/$d.txt" 2>&1 &
  g=$!; while kill -0 $g 2>/dev/null && [ $(($(date +%s)-a)) -lt ${LIMIT:-40} ]; do sleep 0.3; done; late=; kill -9 $g 2>/dev/null && late=" STOPPED"; wait $g 2>/dev/null; c=$?
  last=$(ls "$t" | grep png | tail -1); [ -n "$last" ] && cp "$t/$last" "$out/$d.png"
  echo "$d $c $(($(date +%s)-a))s $(ls "$t" | grep -c png) pictures, $(grep -c 'ERROR' "$out/$d.txt") errors$late"; rm -r "$t"
done
