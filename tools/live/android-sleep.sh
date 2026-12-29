#!/system/bin/sh
# On the tablet in Android, as root: how deep the chip sleeps there with the screen dark. Reads counters only, touches no register and no power chip.
# tools/live/android-sleep.sh is copied to /data/local/tmp and run by tools/live/android-sleep-run.sh.
D=/sys/kernel/debug; mine=; [ -d $D/cpuss_telemetry ] || { mount -t debugfs none $D 2>/dev/null && mine=1; }
T=$D/cpuss_telemetry
all() { for f in $(find $T/soc $T/cluster_* $T/core_* -type f 2>/dev/null); do echo "${f#$T/} $(cat $f 2>/dev/null)"; done; }
chip() { for f in $D/qcom_stats/aosd $D/qcom_stats/cxsd $D/qcom_stats/ddr $D/qcom_stats/apss; do [ -r $f ] && echo "${f##*/} $(tr '\n' ' ' < $f)"; done; }
echo "== there"; ls -d $T $D/qcom_cpuss_sleep_stats $D/qcom_stats 2>&1; uptime
echo "== where the counters are in memory"; grep -i "telemetry" /proc/vmallocinfo | sed 's/^0x[0-9a-f]*-0x[0-9a-f]* *//' | head -8
echo "== names"; cat $T/counter_info 2>/dev/null | tail -n +8
echo "== wake locks"; cat /sys/power/wake_lock 2>/dev/null | head -c 300; echo
input keyevent 223; sleep 6; all > /data/local/tmp/sleep-a; chip > /data/local/tmp/sleep-ca; sleep 25; all > /data/local/tmp/sleep-b; chip > /data/local/tmp/sleep-cb
echo "== in 25 s dark: name, before, after"; paste -d' ' /data/local/tmp/sleep-a /data/local/tmp/sleep-b | awk '{print $1, $2, $4, "+" ($4-$2)}'
echo "== the chip before"; cat /data/local/tmp/sleep-ca; echo "== and after"; cat /data/local/tmp/sleep-cb
rm -f /data/local/tmp/sleep-a /data/local/tmp/sleep-b /data/local/tmp/sleep-ca /data/local/tmp/sleep-cb; [ -n "$mine" ] && umount $D 2>/dev/null; echo "read"
