# cool.sh: while many.sh runs, stops the demos at 43.0 degrees and lets them go on below 41.5 (tablet)
s=0; while pgrep -f many.sh >/dev/null; do t=$(ioreg -rn AppleSmartBattery | grep -m1 '"Temperature"' | grep -o '[0-9]*$')
 if [ $s = 0 ] && [ "$t" -ge 4300 ]; then pkill -STOP -x Godot; s=1; echo "$(date +%T) $t stopped"; elif [ $s = 1 ] && [ "$t" -lt 4150 ]; then pkill -CONT -x Godot; s=0; echo "$(date +%T) $t on"; fi; sleep 5; done; pkill -CONT -x Godot; echo end
