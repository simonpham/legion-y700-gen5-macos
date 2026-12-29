#!/bin/bash
# tools/live/android-sleep-run.sh > FILE: runs android-sleep.sh on the tablet while it is in Android. About 40 seconds.
cd "$(dirname "$0")/../.." || exit 1; export ADB_LIBUSB=0
D=$(adb devices -l | awk '/model:TB323FU/ && $2=="device"{print $1}'); [ -n "$D" ] || { echo "the tablet is not in Android"; exit 1; }; export ANDROID_SERIAL=$D
adb push -Z tools/live/android-sleep.sh /data/local/tmp/android-sleep.sh >/dev/null 2>&1 || exit 1
perl -e 'alarm 70; exec @ARGV' adb shell "su -c 'sh /data/local/tmp/android-sleep.sh'"; adb shell "rm -f /data/local/tmp/android-sleep.sh"
