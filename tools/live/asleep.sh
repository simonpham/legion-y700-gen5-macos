# tools/live/asleep.sh, on the tablet: watts and wake-ups a second for N seconds as it is now:  tools/live/tablet.sh "bash -s 60" < tools/live/asleep.sh
# The list has to hold every program (-n): with the first 400 only, WindowServer was missing in one of the two readings, and its total since the start became "466 a second".
wakes() { top -l 2 -s 1 -n 3000 -stats pid,idlew,command 2>/dev/null | awk '/^PID/{n++; next} n==2 && $1+0==$1 {x=$2; sub(/[+-].*/,"",x); t+=x; if($1==0)k=x; if($3=="WindowServer")w=x; if($0~/Google/)g+=x} END {print k+0, w+0, g+0, t+0}'; }
[ -n "$2" ] && { eval "$2" >/dev/null 2>&1; sleep 7; }
echo "screen: $(sysctl -n debug.baldur_screen)"; read k0 w0 g0 t0 < <(wakes); s=0; n=0; l=99999; b=$(date +%s)
while [ $(( $(date +%s) - b )) -lt $1 ]; do sleep 2; v=$(sysctl -n debug.baldur_draw); s=$((s+v)); n=$((n+1)); [ $v -lt $l ] && l=$v; done
read k1 w1 g1 t1 < <(wakes); d=$(( $(date +%s) - b )); echo "$((s/n)) mW (least $l); wake-ups a second: kernel $(((k1-k0)/d)), WindowServer $(((w1-w0)/d)), Chrome $(((g1-g0)/d)), all $(((t1-t0)/d))"; uptime | sed 's/.*load/load/'
