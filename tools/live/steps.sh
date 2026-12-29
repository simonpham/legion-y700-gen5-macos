#!/bin/bash
# tools/live/steps.sh LABEL SECONDS "NAME: COMMAND" ...   what each step costs or saves, on the battery although the cable is in (debug.baldur_on_battery).
# The tablet does it all by itself and writes it down; the network is quiet meanwhile. A step's first 12 s are not counted. Ends with the charger on again.
# The battery is asked every 20 s: 60 s a step give three readings.
# Result: logs/power/LABEL.txt, one line a step: the middle, least and most milliwatts, temperature, share of a core that programs used, whether the panel is
# lit (macOS itself does not know when the power key made it dark: a "lit" measurement of 29 December was a dark one), the graphics chip's clock, the readings.
cd "$(dirname "$0")/../.." || exit 1
label=$1 seconds=$2; shift 2; out=port/logs/power/$label.txt
total=$(( ($# * (seconds + 13)) + 60 )); [ $total -le 1200 ] || { echo "longer than the 1200 s the charger can be held off"; exit 1; }
{ echo "cd ~/.y700; exec > steps.txt 2>&1 < /dev/null"
  echo 'cpu() { ps -Ao time= | awk "{n=split(\$1,t,\":\"); s=0; for(i=1;i<=n;i++) s=s*60+t[i]; a+=s} END{print a}"; }'
  # the graphics chip's average clock between two readings, and what the heat allowed at both: watts at different clocks are not to be compared
  echo 'gpu() { [ -n "$2" ] || { echo "graphics clock unknown"; return; }; printf "%s\n%s\n" "$1" "$2" | awk "{for(i=1;i<=NF;i++){if(\$i==\"allows\"){h=\$(i+1); of=\$(i+3)} if(\$i==\"total\"){t=\$(i+1); m=\$(i+3)}} if(NR==1){t0=t;m0=m;h0=h}} END{sub(/;/,\"\",of); printf \"graphics %.0f MHz on average, heat allows %s, then %s of %s\", (t>t0?(m-m0)/(t-t0):0), h0, h, of}"; }'
  echo "sysctl -w debug.baldur_on_battery=$total"
  echo 'for i in $(seq 30); do ioreg -rn AppleSmartBattery | grep -q "\"ExternalConnected\" = No" && break; sleep 1; done; sleep 5'
  for step in "$@"; do name=${step%%:*} command=${step#*:}
      echo "echo '# $name'; ($command) >/dev/null 2>&1; sleep 12; a=\$(cpu); c=\$(sysctl -n debug.baldur_gpu_clock 2>/dev/null); for i in \$(seq $((seconds / 2))); do sysctl -n debug.baldur_draw; sleep 2; done > r; sort -n r > v; b=\$(cpu); g=\$(gpu \"\$c\" \"\$(sysctl -n debug.baldur_gpu_clock 2>/dev/null)\")"
      echo "awk -v n='$name' -v s=$seconds -v a=\$a -v b=\$b -v t=\$(ioreg -rn AppleSmartBattery | awk '/\"Temperature\" =/{print \$NF/100}') -v h=\$(sysctl -n debug.baldur_on_battery) -v p=\"\$(sysctl -n debug.baldur_screen 2>/dev/null || echo 'screen unknown')\" -v g=\"\$g\" '{v[NR]=\$1} END{printf \"%-34s %6d mW (%d to %d)  %.1f C  programs %.0f %%  %s, %s, battery for %s s more, %s\\n\", n, v[int((NR+1)/2)], v[1], v[NR], t, 100*(b-a)/s, p, g, h, r}' r=\"\$(uniq r | tr '\n' ' ')\" v"
  done
  echo 'sysctl -w debug.baldur_on_battery=0; echo END'; } > /tmp/steps.$$
perl -e 'alarm 20; exec @ARGV' tools/live/tablet.sh 'mkdir -p ~/.y700; cat > ~/.y700/steps.sh; (nohup bash ~/.y700/steps.sh >/dev/null 2>&1 &)' < /tmp/steps.$$; rm -f /tmp/steps.$$
echo "$(date +%T) started, about $((total - 60 + 20)) s"; sleep $((total - 50))
for i in $(seq 30); do perl -e 'alarm 15; exec @ARGV' tools/live/tablet.sh 'cat ~/.y700/steps.txt' > "$out" 2>/dev/null; grep -q '^END' "$out" && break; sleep 5; done
grep "mW" "$out"
