#!/bin/bash
# on the tablet: pointer.sh ROUNDS SECONDS: watts, GPU time and processor time of WindowServer with a still and with a moving pointer, in turns. The screen must be lit.
P=~/.y700/pointer; ws=$(pgrep -x WindowServer)
gpu() { sysctl -n debug.baldur_gpu_programs | awk -v p="$1" '$1==p {print $2, $3}'; }
cpu() { ps -o time= -p "$ws" | awk -F'[:.]' '{print ($1*60+$2)*100+$3}'; }
for r in $(seq "$1"); do for k in still moving; do
    read -r g0 j0 <<< "$(gpu "$ws")"; read -r k0 n0 <<< "$(gpu 0)"; c0=$(cpu); w=0; n=0
    if [ $k = moving ]; then "$P" "$2" >/dev/null & fi
    for _ in $(seq "$2"); do sleep 1; w=$((w + $(sysctl -n debug.baldur_draw | grep -oE -- '-?[0-9]+' | head -1))); n=$((n+1)); done; wait
    read -r g1 j1 <<< "$(gpu "$ws")"; read -r k1 n1 <<< "$(gpu 0)"; c1=$(cpu)
    echo "$k: $((w/n)) mW, WindowServer GPU $((g1-g0)) ms in $((j1-j0)) jobs, turning $((k1-k0)) ms in $((n1-n0)), processor $(( (c1-c0)*10 )) ms, in $2 s"
done; done
