#!/bin/bash
# tools/live/record.sh MINUTES OUT: a reading every 15 s in OUT (the same as sample.sh takes, one after the other); record.py OUT makes a table of it.
set -eu
here=$(cd "$(dirname "$0")" && pwd); n=$((${1:?minutes} * 4))
"$here/tablet.sh" "for i in \$(seq $n); do echo '#ps'; ps -Ao pid=,time=,comm= ; echo '#gpu'; sysctl -n debug.baldur_gpu_programs; echo '#bat'; ioreg -rn AppleSmartBattery | grep -E '^[ |]*\"(Temperature|InstantAmperage|Voltage|ExternalConnected|CurrentCapacity)\"'; echo '#up'; sysctl -n kern.boottime; date +%s; sysctl -n vm.loadavg; pmset -g therm | grep -E 'Speed_Limit|Warning Level'; echo '#####'; sleep 14; done" > "${2:?file}"
