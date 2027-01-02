#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# new-disk.sh: a file of its own on the tablet for another macOS, with a larger volume, beside the one in use, and the user's volume carried over into it. Android must run.
# The file in use is only read, so its images start as before. Nothing is ever deleted here. Each step can be repeated; what is done already is left alone.
#   BALDUR_MACOS=macos-27.3.1-26C91 tools/new-disk.sh look   OLD SYSTEM.img    how large it gets and how much is free; changes nothing
#                        …          tools/new-disk.sh make   OLD SYSTEM.img    makes the file, writes down where it lies, and the seed for the larger volume
#                        …          tools/new-disk.sh system SYSTEM.img        writes the system's image into it, in parts that are compared one by one
#                        …          tools/new-disk.sh move   OLD               carries over everything macOS has written (tools/storemove)
# OLD: the macOS whose volume it is (macos-27.3-26C5035r). The new volume's size: data_gib in board.toml. Places: tools/places.py.
set -euo pipefail
export ADB_LIBUSB=0
cd "$(dirname "$0")/.."; source tools/macos-build.sh
T=${BALDUR_TABLET_DIR:-/data/local/tmp} FLASH=${BALDUR_FLASH:-/dev/block/by-name/userdata}
PART=$((${BALDUR_PART_MIB:-128} << 20))                            # these three: tools/new-disk-test.py
NEW=$T/$MACOS.img KEEP=$((20 << 30))                               # Android keeps 20 GiB free at least
die() { echo "STOP: $*" >&2; exit 1; }
places() { venv/bin/python -I tools/places.py "$@"; }
root() { adb shell "su -c '$1'" | tr -d '\r'; }                   # no single quotes in $1
sum() { shasum -a 256 | cut -c1-64; }
lies_at() {  # FILE EXTENTS.txt: the file is on the tablet, in the places this Mac has written down
  local now; now=$(root "$T/pinfile extents $1 2>/dev/null")
  [ -n "$now" ] && [ "$now" = "$(grep -v total "$2" 2>/dev/null)" ]
}

old_disk() {  # OLD: its folder; the file must lie where its images think it does
  OLD=$1; [ "$OLD" != "$MACOS" ] || die "the old and the new macOS are the same: set BALDUR_MACOS"
  OLDDISK=$(BALDUR_MACOS=$OLD bash -c 'source tools/macos-build.sh; echo $MACOS_DISK'); [ -f "$OLDDISK/extents.txt" ] || die "$OLD has no file on the tablet"
  OLDFILE=$(BALDUR_MACOS=$OLD places file)
  lies_at "$OLDFILE" "$OLDDISK/extents.txt" || die "$OLDFILE does not lie where its images think it does"
}
tablet() {  # the tablet and nothing else that may be connected, and the helpers of this version on it
  ANDROID_SERIAL=${ANDROID_SERIAL:-$(adb devices -l | awk '/model:TB323FU/ && $2=="device"{print $1; exit}')}; export ANDROID_SERIAL
  [ -n "$ANDROID_SERIAL" ] || die "the tablet is not connected"
  [ "$(root 'id -u')" = 0 ] || die "no root"
  for program in tools/pinfile tools/storemove/storemove; do
    [ -x $program ] || die "$program is not built (docs/from-zero.md, step 9; tools/storemove/build.sh)"
    local name; name=$(basename $program)
    [ "$(root "sha256sum $T/$name 2>/dev/null" | cut -c1-64)" = "$(sum < $program)" ] || { adb push $program "$T/$name" > /dev/null; root "chmod 755 $T/$name"; }
  done
}
look() {
  [ -f "$2" ] || die "no system image $2"
  old_disk "$1"; SIZE=$(places size "$(stat -f %z "$2")")
  FREE=$(( $(root "stat -f -c %a $T") * $(root "stat -f -c %S $T") ))
  THERE=$(root "stat -c %s $NEW 2>/dev/null" || true)
  echo "$NEW: $((SIZE >> 30)) GiB; free in Android: $((FREE >> 30)) GiB, afterwards $(( (FREE - SIZE) >> 30 ))${THERE:+; it is there already, $THERE bytes}"
}
make_disk() {
  look "$1" "$2"
  if [ -n "$THERE" ]; then
    [ "$THERE" = "$SIZE" ] && [ -f "$MACOS_DISK/extents.txt" ] || die "$NEW is there with another size, or this Mac does not know where it lies. Look at it first; it is not touched"
  else
    [ $((FREE - SIZE)) -ge $KEEP ] || die "Android would have less than $((KEEP >> 30)) GiB left"
    [ "$(root "$T/pinfile create $NEW $SIZE")" = pinned ] || die "the file could not be made"
    # What Android left in this place is no store, no log and no report of ours. Only now: later there is a volume.
    root "$T/pinfile zeroat $NEW $FLASH $(places store $SIZE) 4096 2>/dev/null"
    root "$T/pinfile zeroat $NEW $FLASH $(places export $SIZE) $((SIZE - $(places export $SIZE))) 2>/dev/null"
  fi
  mkdir -p "$MACOS_DISK"; echo "$NEW" > "$MACOS_DISK/path"
  root "$T/pinfile extents $NEW" > "$MACOS_DISK/extents.txt.new"
  python3 -I src/UniXNU-baldur/tools/pinned-extents-header.py "$MACOS_DISK/extents.txt.new" "$MACOS_DISK/table.h"; rm "$MACOS_DISK/table.h"
  if [ -f "$MACOS_DISK/extents.txt" ]; then
    cmp -s "$MACOS_DISK/extents.txt" "$MACOS_DISK/extents.txt.new" || die "$NEW has moved since it was made"
  fi
  mv "$MACOS_DISK/extents.txt.new" "$MACOS_DISK/extents.txt"
  [ -f "$MACOS_DISK/data-seed.img" ] || (umask 077; python3 -I tools/grow-seed.py "$OLDDISK/data-seed.img" "$MACOS_DISK/data-seed.img" "$(places gib)")
  [ "$(places bytes)" = "$SIZE" ] && [ "$(places store)" -ge "$(stat -f %z "$2")" ] || die "the sizes do not fit together"
  echo "$NEW is made, in $(grep -cv total "$MACOS_DISK/extents.txt") pieces"
}
on_flash() { root "echo 3 > /proc/sys/vm/drop_caches; $T/pinfile readat $NEW $FLASH $1 $2 2>/dev/null | sha256sum" | cut -c1-64; }
system() {
  local image=$1 size at count want tries wrote=0
  [ -f "$image" ] || die "no system image $image"
  lies_at "$NEW" "$MACOS_DISK/extents.txt" || die "$NEW is not there, or it has moved"
  size=$(stat -f %z "$image"); [ "$size" -le "$(places store)" ] || die "the image is too large"
  PIECE=$(mktemp); trap 'rm -f "$PIECE"' EXIT
  for ((at = 0; at < size; at += PART)); do
    count=$((size - at < PART ? size - at : PART))
    dd if="$image" bs=1048576 skip=$((at >> 20)) count=$((PART >> 20)) of="$PIECE" 2>/dev/null; want=$(sum < "$PIECE")
    [ "$(on_flash $at $count)" != "$want" ] || continue
    for tries in 1 2 3 4 5 6; do                                   # the USB link stalls now and then: small parts, a time limit, a fresh connection
      perl -e 'alarm 40; exec @ARGV' adb push -Z "$PIECE" "$T/part.bin" > /dev/null 2>&1 || true
      [ "$(root "sha256sum $T/part.bin" | cut -c1-64)" = "$want" ] && break
      [ $tries -lt 6 ] || die "part at $at could not be sent"
      adb kill-server; adb start-server > /dev/null 2>&1; perl -e 'alarm 30; exec @ARGV' adb wait-for-device || true
    done
    root "$T/pinfile writeat $NEW $FLASH $at < $T/part.bin 2>/dev/null; rm -f $T/part.bin"
    [ "$(on_flash $at $count)" = "$want" ] || die "part at $at reads back differently"
    wrote=$((wrote + 1)); [ $((wrote % 16)) != 0 ] || echo "$((at * 100 / size)) %"
  done
  [ "$(on_flash 0 "$size")" = "$(sum < "$image")" ] || die "the whole image reads back differently"
  echo "the system is in $NEW: $size bytes, $wrote parts written, read back from the flash"
}
move() {
  old_disk "$1"
  lies_at "$NEW" "$MACOS_DISK/extents.txt" || die "$NEW is not there, or it has moved"
  local from to
  from=$(python3 -I tools/grow-seed.py "$OLDDISK/data-seed.img"); to=$(python3 -I tools/grow-seed.py "$MACOS_DISK/data-seed.img")      # "pages N sum S"
  # shellcheck disable=SC2086
  set -- $from $to
  root "$T/storemove $FLASH $OLDFILE $(BALDUR_MACOS=$OLD places store) $2 $4 $NEW $(places store) $6 $8; echo ended \$?" | tee /dev/stderr | grep -qx "ended 0" || die "not moved; the old file is as it was"
  echo "moved: the volume of $OLD is in $NEW. What $OLD writes from now on is not."
}
case ${1:-} in
  look) tablet; look "${2:?OLD}" "${3:?SYSTEM.img}" ;;
  make) tablet; make_disk "${2:?OLD}" "${3:?SYSTEM.img}" ;;
  system) tablet; system "${2:?SYSTEM.img}" ;;
  move) tablet; move "${2:?OLD}" ;;
  *) sed -n 3,11p "$0"; exit 1 ;;
esac
