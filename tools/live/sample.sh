#!/bin/bash
# tools/live/sample.sh SECONDS [LABEL]: what the tablet's programs cost in that time, without root: processor time and graphics time per program,
# the battery's temperature and current. The processors' own temperatures are only in the kernel's log (tools/pull-log.sh, after a restart).
set -eu
here=$(cd "$(dirname "$0")" && pwd); s=${1:?seconds}
"$here/tablet.sh" "one() { echo '#ps'; ps -Ao pid=,time=,comm= ; echo '#gpu'; sysctl -n debug.baldur_gpu_programs; echo '#bat'; ioreg -rn AppleSmartBattery | grep -E '^[ |]*\"(Temperature|InstantAmperage|Voltage|ExternalConnected|CurrentCapacity)\"'; echo '#up'; sysctl -n kern.boottime; date +%s; sysctl -n vm.loadavg; }; one; echo '#####'; sleep $s; one" |
python3 -I "$here/sample.py" "$s" "${2:-}"
