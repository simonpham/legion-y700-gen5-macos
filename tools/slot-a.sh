#!/bin/bash
# macOS in slot a, Android stays in slot b. Every step refuses when the tablet is not as expected.
#   slot-a.sh check               read only: slots, partitions, the files that hold a macOS
#   slot-a.sh install IMAGE       write IMAGE to boot_a, and slot b's Lenovo-signed vbmeta_system + pvmfw to slot a; read back
#   slot-a.sh module              put the KernelSU module "Start macOS" on the tablet (works after the next Android start)
#   slot-a.sh start               let that module start macOS: slot a for ONE try, then restart
#   slot-a.sh undo                put Lenovo's own boot_a, vbmeta_system_a and pvmfw_a back; read back
# An image belongs to one file with one macOS in it: images/DISKS, written by make-slot-a-image.sh. The files: local/disks in the port's folder.
set -euo pipefail
export ADB_LIBUSB=0
cd "$(dirname "$0")/.."
T=/data/local/tmp BC=android.hardware.boot.IBootControl/default
DISKS=port/local/disks
MODULE=/data/adb/modules/start_macos REC=/data/adb/start_macos   # the module's record of the image that is in boot_a
die() { echo "STOP: $*" >&2; exit 1; }
# Always the tablet, whatever else is connected (a phone over wireless debugging was, 2026-12-26).
ANDROID_SERIAL=$(adb devices -l 2>/dev/null | awk '/model:TB323FU/ && $2=="device"{print $1; exit}'); export ANDROID_SERIAL
[ -n "$ANDROID_SERIAL" ] || { echo "stop: the tablet is not connected"; exit 1; }
root() { adb shell "su -c '$1'" | tr -d '\r'; }
hash_mac() { shasum -a 256 "$1" | cut -c1-64; }
hash_part() { root "sha256sum /dev/block/by-name/$1" | cut -c1-64; }
call() { root "service call $BC $*" | grep -oE '[0-9a-f]{8} [0-9a-f]{8}' | head -1; }

ready() {  # adb answers long before Android has started, and a restart in between makes it ask for recovery (as in start-macos/module/start.sh)
  local t
  for t in $(seq 75); do [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && return 0; sleep 2; done
  die "Android has not finished starting after 150 s"
}
check() {
  (cd images && tr '\n' '\0' < SHA256SUMS | xargs -0 -n 1 -P "$(sysctl -n hw.perflevel0.physicalcpu)" sh -c 'echo "$1" | shasum -a 256 -c --quiet' _) || die "a file in images/ is damaged"      # several at once: each is 100 MB
  [ "$(root 'getprop ro.boot.slot_suffix')" = _b ] || die "Android does not run from slot b"
  [ "$(root 'id -u')" = 0 ] || die "no root"
  [ "$(call 7 i32 1)" = "00000000 00000001" ] || die "slot b is not marked successful: no way back"
  [ "$(call 4)" = "00000000 00000000" ] || die "an Android update is being merged"
  local asked; asked=$(root "head -c 32 /dev/block/by-name/misc; echo ." | tr '\000' '\n' | sed -n 1p)      # as in start-macos/module/start.sh
  [ -z "$asked" ] || [ "$asked" = 0000000 ] || die "Android has asked for \"$asked\" at its next start (misc): from macOS there would be no way back. Restart Android first"
  [ "$(hash_part vbmeta_system_b)" = "$(hash_mac images/slot-b-vbmeta_system.img)" ] || die "vbmeta_system_b changed since the backup"
  [ "$(hash_part pvmfw_b)" = "$(hash_mac images/slot-b-pvmfw.img)" ] || die "pvmfw_b changed since the backup"
  local d n=0
  for d in $DISKS/*/; do [ -f "$d/path" ] || continue; lies_at "$(cat "$d/path")" "$d/extents.txt" || die "$(cat "$d/path") is gone or has moved: do not start macOS"; n=$((n + 1)); done
  [ $n -gt 0 ] || die "no macOS file is known here"
  echo "check ok: Android in slot b, slot b good, macOS file in place"
}
lies_at() {  # FILE EXTENTS.txt
  local now; now=$(root "$T/pinfile extents $1" 2>/dev/null | grep -v total)
  [ -n "$now" ] && [ "$now" = "$(grep -v total "$2")" ]
}
disk_of() {  # IMAGE: the folder of the file that it belongs to
  local d; d=$(awk -v i="$(basename "$1")" '$1 == i {print $2}' images/DISKS)
  [ -n "$d" ] && [ -f "$DISKS/$d/extents.txt" ] || die "$1: images/DISKS does not say which macOS file it belongs to"
  echo "$DISKS/$d"
}
lim() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }
send() {  # FILE SHA256: the USB link stalls now and then, so with a time limit and a fresh connection for each new try
  local t
  for t in 1 2 3 4 5 6; do
    lim 20 adb push -Z "$1" $T/slot-a.img >/dev/null 2>&1 || true
    [ "$(lim 20 adb shell sha256sum $T/slot-a.img 2>/dev/null | cut -c1-64)" = "$2" ] && return 0
    adb kill-server; sleep 1; adb start-server >/dev/null 2>&1; lim 20 adb wait-for-device || true
  done
  return 1
}
put() {  # FILE PARTITION
  local want size; want=$(hash_mac "$1"); size=$(stat -f %z "$1")
  case $2 in boot_a|vbmeta_system_a|pvmfw_a) ;; *) die "$2 is not one of the three partitions of slot a";; esac
  [ "$(root "blockdev --getsize64 /dev/block/by-name/$2")" = "$size" ] || die "$1 does not have the size of $2"
  if [ "$(hash_part $2)" = "$want" ]; then echo "$2: already right"; return; fi
  send "$1" "$want" || die "$1 could not be sent, $2 not written"
  root "dd if=$T/slot-a.img of=/dev/block/by-name/$2 bs=1048576 conv=fsync 2>/dev/null; sync; echo 3 > /proc/sys/vm/drop_caches; rm -f $T/slot-a.img"
  [ "$(hash_part $2)" = "$want" ] || die "$2 reads back wrong"
  echo "$2: written and read back"
}
unpack() {  # IMAGE: older ones lie there as IMAGE.zst; the sum of what is inside stands in PACKED-CONTENT
  [ -n "$1" ] && [ -f "$1.zst" ] || die "which image?"
  zstd -q -d "$1.zst" -o "$1" && (cd images && grep "  $(basename "$1")\$" PACKED-CONTENT | shasum -a 256 -c --quiet) || { rm -f "$1"; die "$1.zst does not unpack to what it was"; }
}
record() {  # IMAGE DISK: what the module compares boot_a and the macOS file with
  root "mkdir -p $REC"; grep -v total "$2/extents.txt" | root "cat > $REC/extents.txt"; root "cat > $REC/file" < "$2/path"; hash_mac "$1" | root "cat > $REC/boot_a.sha256"
  [ "$(root "cat $REC/boot_a.sha256")" = "$(hash_mac "$1")" ] || die "the module's record could not be written"
}
case ${1:-} in check|install|module|start|undo) ready ;; esac
case ${1:-} in
  check) check ;;
  install)
    [ -f "${2:-}" ] || unpack "${2:-}"; disk=$(disk_of "$2"); check
    root "rm -rf $REC"
    put images/slot-b-pvmfw.img pvmfw_a; put images/slot-b-vbmeta_system.img vbmeta_system_a; put "$2" boot_a; record "$2" "$disk" ;;
  module)
    check; start-macos/build.sh >/dev/null; adb push start-macos/start-macos.zip $T/start-macos.zip >/dev/null
    for d in $DISKS/*/; do            # a record from before 1.2 does not name the file
      [ "$(root "cat $REC/extents.txt 2>/dev/null")" != "$(grep -v total "$d/extents.txt")" ] || root "cat > $REC/file" < "$d/path"
    done
    root "/data/adb/ksud module install $T/start-macos.zip; rm -f $T/start-macos.zip"; echo "restart Android once, then: slot-a.sh start, or the button in KernelSU" ;;
  undo)
    check; root "rm -rf $REC"; put images/stock-boot_a.img boot_a; put images/stock-vbmeta_system_a.img vbmeta_system_a; put images/stock-pvmfw_a.img pvmfw_a ;;
  start)
    root "[ -f $MODULE/start.sh ] && echo yes" | grep yes >/dev/null || die "the module is not on the tablet: slot-a.sh module"
    root "sh $MODULE/start.sh start" ;;
  *) sed -n 2,8p "$0"; exit 1 ;;
esac
