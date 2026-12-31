# many.sh OUT DEMO... (tablet, in ~/.y700/games/godot): three demos at a time with the trial driver in ~/.y700/try, or with TRY= the image's. Results in OUT/results.
cd ~/.y700/games/godot; out=$1; shift; mkdir -p $out; export TRY=${TRY-1} LIMIT=${LIMIT:-60}
printf '%s\n' "$@" | xargs -P 3 -n 1 bash shots.sh $PWD $PWD/$out 60 >> $out/results 2>&1
echo "done $(date +%T) battery $(ioreg -rn AppleSmartBattery | grep -m1 '"Temperature"' | grep -o '[0-9]*$')" >> $out/results
