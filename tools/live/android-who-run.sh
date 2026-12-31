#!/bin/bash
# tools/live/android-who-run.sh FILE [SECONDS]: runs android-who.sh on the tablet while it is in Android, waits until the cable link is back, and brings its answer. About 90 seconds.
cd "$(dirname "$0")/../.." || exit 1; export ADB_LIBUSB=0
D=$(adb devices -l | awk '/model:TB323FU/ && $2=="device"{print $1}'); [ -n "$D" ] || { echo "the tablet is not in Android"; exit 1; }; export ANDROID_SERIAL=$D
[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ] || { echo "Android has not started yet"; exit 1; }
adb push -Z tools/live/android-who.sh /data/local/tmp/android-who.sh >/dev/null 2>&1 || exit 1
adb shell "su -c 'rm -rf /data/local/tmp/who; setsid nohup sh /data/local/tmp/android-who.sh ${2:-25} >/dev/null 2>&1 &'"
for i in $(seq 1 100); do
    sleep 2; adb devices | grep -q "^$D.device" || continue
    [ "$(perl -e 'alarm 5; exec @ARGV' adb shell "su -c 'ls /data/local/tmp/who/over 2>/dev/null'" | wc -l)" -gt 0 ] && break
done
adb shell "su -c 'cat /data/local/tmp/who/result.txt'" > "$1"; adb shell "su -c 'cat /data/local/tmp/who/trace.txt'" > "${1%.txt}-trace.txt"; wc -l "$1" "${1%.txt}-trace.txt"
adb shell "su -c 'rm -rf /data/local/tmp/who /data/local/tmp/android-who.sh'"
