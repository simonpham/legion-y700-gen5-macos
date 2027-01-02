#!/bin/bash
# Read the log window from the pinned file on Android and decode it. usage: pull-log.sh N
set -e
L=$(cd "$(dirname "$0")/.." && pwd); N=$1; at() { $L/venv/bin/python $L/tools/places.py $1; }; FILE=$(at file); LOG=$(at log)
adb shell -n "su -c '/data/local/tmp/pinfile readat $FILE /dev/block/by-name/userdata $LOG 33554432 > /data/local/tmp/log.bin; chmod 644 /data/local/tmp/log.bin'"
mkdir -p $L/logs
adb pull /data/local/tmp/log.bin $L/logs/m3-log$N.bin </dev/null
cd $L/src/UniXNU-sheng; $L/venv/bin/python scripts/read-sheng-log.py --decode $L/logs/m3-log$N.bin --out $L/logs/m3-log$N >/dev/null
$L/venv/bin/python -I $L/tools/pull-earlier-logs.py $L/logs/earlier      # of the runs before it, those not fetched yet
ls -d $L/logs/m3-log$N/*/
