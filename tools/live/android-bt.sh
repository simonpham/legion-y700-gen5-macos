#!/bin/bash
# tools/live/android-bt.sh FOLDER: with the tablet in Android (KernelSU root for the shell): how Android's own driver talks to the Bluetooth chip, as a yardstick
# for the chip's sleep (BACKLOG 229). Reads only; the one thing it changes is Bluetooth itself, which it turns off and on again once, to see the start.
#   firmware.txt  the files that the chip is given        props.txt   what Android says about the chip
#   events.txt    the kernel's traces of serial lines     trace.txt   those of the start and of 40 s at rest
#   hal.txt       what the service wrote at the start     hal/        the service itself (a vendor file: never commit it)
set -eu
out=${1:?a folder}; mkdir -p "$out/hal"
root() { adb shell "su -c sh" ; }
root > "$out/firmware.txt" 2>&1 <<'S'
ls -la /vendor/bt_firmware/image /vendor/firmware/*bt* /vendor/firmware/qca 2>/dev/null
ls -la /vendor/bin/hw 2>/dev/null | grep -i blue
ls -la /vendor/lib64 2>/dev/null | grep -iE "bluetooth|libbt|btnv|soc_helper"
S
root > "$out/props.txt" 2>&1 <<'S'
getprop | grep -iE "bluetooth|\.bt\." | grep -viE "address|bdaddr|name"
settings get global bluetooth_on
S
root > "$out/events.txt" 2>&1 <<'S'
mount | grep -E "debugfs|tracefs"
ls -d /sys/kernel/tracing/events/*/* 2>/dev/null | grep -iE "serial|geni|uart|btpower|qcom_bt|hci"
ls /sys/kernel/debug/ipc_logging 2>/dev/null | head -400
ls -la /sys/kernel/debug 2>/dev/null | head -60
S
for f in $(grep -oE "[^ ]*(bluetooth|libbt|btnv|soc_helper)[^ ]*$" "$out/firmware.txt" | sort -u); do
    for d in /vendor/bin/hw /vendor/lib64; do adb shell "su -c 'cat $d/$f 2>/dev/null'" < /dev/null > "$out/hal/$f.part" || true
        if [ -s "$out/hal/$f.part" ]; then mv "$out/hal/$f.part" "$out/hal/$f"; else rm -f "$out/hal/$f.part"; fi; done; done
root > "$out/trace.txt" 2>&1 <<'S'
t=/sys/kernel/tracing; [ -d $t/events ] || t=/sys/kernel/debug/tracing
cd $t || exit 0
was=$(cat tracing_on)
echo 0 > tracing_on; echo > trace; echo 8192 > buffer_size_kb
on=; for e in $(ls -d events/*/* 2>/dev/null | grep -iE "serial|geni_uart|uart|btpower"); do [ -f $e/enable ] && echo 1 > $e/enable && on="$on $e"; done
echo "events on:$on"
echo 1 > tracing_on
date "+turning Bluetooth off %T"; svc bluetooth disable; sleep 5; date "+and on %T"; svc bluetooth enable; sleep 12; date "+at rest from here %T"; cat /proc/uptime; sleep 40
echo 0 > tracing_on; for e in $on; do echo 0 > $e/enable; done
cat trace | cut -c1-400 | head -60000
echo > trace; echo $was > tracing_on
S
root > "$out/hal.txt" 2>&1 <<'S'
logcat -d -b all -t 20000 | grep -iE "bluetooth@|bluetooth.*(hal|qti|service-q)|patch|ibs|PeriP|peri|uart_ctrl|hci_uart|HciUart|nvm|vendor\.qti\.bluetooth|sleep_ind|wake_ind" | grep -viE "([0-9a-f]{2}:){5}[0-9a-f]{2}" | tail -3000
S
wc -l "$out"/*.txt; ls -la "$out/hal"
