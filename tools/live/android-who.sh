#!/system/bin/sh
# On the tablet in Android, as root: who asks the always-on processor for what, awake and around a real sleep. Copied and run by android-who-run.sh.
# It reads debugfs, turns the screen off, takes the USB port's role away (its cable keeps Android awake), lets the clock wake the tablet after SECONDS, and puts the port back.
W=/data/local/tmp/who; D=/sys/kernel/debug; O=$W/result.txt; SECONDS_ASLEEP=${1:-25}
mkdir -p $W; rm -f $W/over; exec >$O 2>&1
(sleep 200; [ -f $W/over ] || { echo "the script did not come to its end: restart"; sync; reboot; }) &
[ -d $D/qcom_stats ] || mount -t debugfs none $D
stats() { echo "=== $1, up $(cut -d' ' -f1 /proc/uptime)"; for f in $(find $D/qcom_stats -type f | sort); do echo "--- ${f#$D/qcom_stats/}"; head -c 4000 $f; echo; done; }
vx() { for f in $(find $D/sys_pm_vx* $D/*sys-pm* -type f 2>/dev/null | sort); do echo "--- ${f#$D/}"; head -c 6000 $f; echo; done; }
ls -d $D/qcom_stats $D/*pm_vx* $D/*sys-pm* 2>/dev/null; ls $D/qcom_stats; find /sys/devices -maxdepth 5 -name debug_enable 2>/dev/null
V=$(find /sys/devices -maxdepth 5 -name debug_enable 2>/dev/null | head -1)
stats awake; vx
T=/sys/kernel/tracing; [ -d $T/events ] || T=$D/tracing; I=$T/instances/who; mkdir -p $I                    # a trace of our own: every request to the controller
echo 16384 > $I/buffer_size_kb; ls $T/events | grep -i "rpmh\|dcvs\|qmp\|psci\|cpuidle\|lpm\|interconnect\|^clk\|regulator\|crm" | tr '\n' ' '; echo
for e in rpmh crm; do [ -d $I/events/$e ] && echo 1 > $I/events/$e/enable; done; echo 1 > $I/tracing_on
input keyevent 223; sleep 4
U=$(ls /sys/class/udc | head -1); G=$(ls -d /config/usb_gadget/g1 2>/dev/null); was=$(cat $G/UDC 2>/dev/null)
R=/sys/class/usb_role/a600000.ssusb-role-switch/role; role=$(cat $R)          # with a cable in, its controller refuses every sleep: the port has no role meanwhile
echo "=== the gadget: $was, the port's role: $role"; echo none > $G/UDC 2>/dev/null; sleep 1; echo none > $R; sleep 4; echo "the role now: $(cat $R), $(cat /sys/devices/platform/soc/a600000.ssusb/mode)"
[ -n "$V" ] && echo 1 > $V
echo "=== asleep from $(cut -d' ' -f1 /proc/uptime)"
for try in 1 2 3 4 5 6; do
    echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +$SECONDS_ASLEEP > /sys/class/rtc/rtc0/wakealarm; from=$(cut -d. -f1 /proc/uptime); wall=$(date +%s)
    echo mem > /sys/power/state; said=$?; echo "try $try: said $said, up $(( $(cut -d. -f1 /proc/uptime) - from )) s, by the clock $(( $(date +%s) - wall )) s"
    (cd /sys/power/suspend_stats && for f in success fail failed_* last_failed_*; do echo -n "$f $(cat $f | tr '\n' ' '); "; done); echo
    [ $(( $(date +%s) - wall )) -gt 10 ] && break; sleep 5
done
echo who > /sys/power/wake_lock       # or Android sleeps again before the port is back, and only the power key wakes it (1 January 2027)
echo "=== awake at $(cut -d' ' -f1 /proc/uptime)"
stats after; vx; [ -n "$V" ] && echo 0 > $V
dmesg 2>&1 | tail -400 | grep -i "suspend\|resum\|cxpc\|vx\|blocked\|wake\|PM:\|abort\|busy" | tail -60
echo 0 > $I/tracing_on; cp $I/trace $W/trace.txt; for e in rpmh crm; do [ -d $I/events/$e ] && echo 0 > $I/events/$e/enable; done; rmdir $I
echo "$role" > $R; sleep 2; echo "$was" > $G/UDC; echo "=== back: $(cat $R), $(cat $G/UDC)"; sync; touch $W/over; echo who > /sys/power/wake_unlock
