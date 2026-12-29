#!/bin/bash
# tools/live/draw.sh MINUTES: every 5 s the time since the start, the milliwatts the tablet takes, the battery's temperature and current, and the
# switches that change what the tablet draws. No root needed.
set -eu
"$(dirname "$0")/tablet.sh" "B=\$(sysctl -n kern.boottime | sed 's/.*{ sec = \([0-9]*\).*/\1/'); for i in \$(seq $((${1:?minutes} * 12))); do
  echo \$((\$(date +%s) - B)) \$(sysctl -n debug.baldur_draw) \$(ioreg -rn AppleSmartBattery | grep -E '^[ |]*\"(Temperature|InstantAmperage)\"' | tr -dc '0-9\n' | tr '\n' ' ') \$(sysctl -n debug.baldur_gpu_floors debug.baldur_cpu_floors debug.baldur_dp_wait); sleep 5; done"
