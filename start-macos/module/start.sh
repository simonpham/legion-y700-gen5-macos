#!/system/bin/sh
# Start macOS from slot a for ONE try; Android stays in slot b. The only place that switches slots: action.sh (KernelSU's button) and the
# Mac's tools/slot-a.sh both call it. usage: start.sh check | start
# Beside it: slot-a-once and pinfile. In $REC, written by the Mac together with the image: boot_a.sha256, file (the
# one with this image's macOS) and extents.txt (where it lies).
HERE=${0%/*} REC=${REC:-/data/adb/start_macos}
BLK=${BLK:-/dev/block/by-name}
SYSRQ=${SYSRQ:-/proc/sysrq-trigger} MOUNTS=${MOUNTS:-/proc/mounts}
BC=android.hardware.boot.IBootControl/default
stop() { echo "STOP: $*"; exit 1; }
# The disk a partition lies on. Never by a fixed letter: Android names its disks in the order in which they answer at that start (29 December 2026:
# sdd, after three days of sde).
disk() { d=$(readlink -f "$BLK/$1") && [ -e "$d" ] && echo "${d%"${d##*[!0-9]}"}"; }
call() { service call $BC "$@" | tr -d '\r' | grep -oE '[0-9a-f]{8} [0-9a-f]{8}' | head -n 1; }
sum() { sha256sum "$1" 2>/dev/null | cut -c1-64; }
same() { a=$(sum "$1"); b=$(sum "$2"); [ ${#a} = 64 ] && [ "$a" = "$b" ]; }

check() {
  [ "$(id -u)" = 0 ] || stop "no root"
  # A restart in the middle of Android's start looks to Android like broken storage: on 30 December 2026 its init was preparing /data/per_boot, failed,
  # and asked for recovery ("set_policy_failed").
  [ "$(getprop sys.boot_completed)" = 1 ] || stop "Android has not finished starting. Wait a minute and try again"
  [ "$(getprop ro.boot.slot_suffix)" = _b ] || stop "Android does not run from slot b"
  [ "$(call 7 i32 1)" = "00000000 00000001" ] || stop "slot b is not marked good, there would be no way back. Android marks it at its next start: restart Android once and try again"
  [ "$(call 4)" = "00000000 00000000" ] || stop "an Android update is not finished"
  # A request for recovery that nobody has answered yet (the first 32 bytes of misc). The boot loader does not use up the one try as long as it stands: every
  # restart goes to macOS and none to Android (30 December 2026), and slot b would start recovery, which may offer to erase everything.
  [ -r "$BLK/misc" ] || stop "misc cannot be read"
  # Only the first word counts. 0000000 is what the boot loader itself leaves when it has done with a word (abl: "erase ffbm mode string").
  asked=$(head -c 32 "$BLK/misc" | tr '\000' '\n' | sed -n 1p); [ -z "$asked" ] || [ "$asked" = 0000000 ] || stop "Android has asked for \"$asked\" at its next start. With that there would be no way back from macOS. Restart Android first"
  LUN=$(disk boot_a); [ -n "$LUN" ] && [ "$LUN" = "$(disk boot_b)" ] || stop "the two slots are not on one disk"
  same $BLK/vbmeta_system_a $BLK/vbmeta_system_b && same $BLK/pvmfw_a $BLK/pvmfw_b || stop "slot a does not fit slot b any more (was Android updated?)"
  want=$(cut -c1-64 "$REC/boot_a.sha256" 2>/dev/null); [ ${#want} = 64 ] || stop "no macOS image was installed"
  [ "$(sum $BLK/boot_a)" = "$want" ] || stop "boot_a does not hold the macOS image"
  file=$(cat "$REC/file" 2>/dev/null); [ -n "$file" ] || stop "it is not written down which file the installed macOS lies in"
  now=$("$HERE/pinfile" extents "$file" 2>/dev/null | tr -d '\r' | grep -v total)
  [ -n "$now" ] && [ "$now" = "$(grep -v total "$REC/extents.txt")" ] || stop "${file##*/} is gone or has moved. Do not start macOS: it would write over other files"
  echo "All checks passed"
}
back() {
  service call $BC 9 i32 1 >/dev/null
  [ "$(call 1)" = "00000000 00000001" ] && stop "$1. Android is the next start again" || stop "$1, AND slot b could not be set again. Do not restart; ask for help"
}
# Not Android's own restart. Before that one its battery driver tells the battery controller that the power goes off (battery_chg_reboot_notify, notice
# 0x47, the same for a restart and for the end). The controller then puts the switch of the first battery (SC7603, register 4, bit 6) into low power and
# the charge pumps and the USB-C chip off. Only its own start undoes that, but on battery the supply can fail before anything runs: black, and dead to
# the power key until a charger is plugged in. So: everything written, the file systems read-only, and the reset by the kernel, without the notice.
restart() {
  sync; echo u >> "$SYSRQ"
  for i in 1 2 3 4 5 6 7 8 9 10; do sleep 1; grep -q '^[^ ]* /data [^ ]* rw' "$MOUNTS" || break; done
  echo b >> "$SYSRQ"; sleep 10
  svc power reboot || reboot              # still here: the kernel did not do it
}
start() {
  check
  service call $BC 9 i32 0 >/dev/null
  [ "$(call 1)" = "00000000 00000000" ] || back "slot a did not become active"
  "$HERE/slot-a-once" $LUN --dry | grep "DRY RUN OK" >/dev/null || back "the one-try check failed"
  "$HERE/slot-a-once" $LUN | grep "SET_TRIES1_OK" >/dev/null || back "one try could not be set"
  echo "Restarting into macOS"; restart
}
case $1 in check) check ;; start) start ;; *) echo "usage: start.sh check | start"; exit 1 ;; esac
