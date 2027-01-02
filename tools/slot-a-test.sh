#!/bin/bash
# tools/slot-a.sh against a pretended tablet: adb is a script that runs the commands here, partitions and the macOS files are small files. usage: slot-a-test.sh
set -u; cd "$(dirname "$0")/.."; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; bad=0
A=macos-27.3-26C5035r B=macos-27.3.1-26C91
new() {  # a healthy tablet with two macOS files, and a copy of the repository's folders the script uses
  rm -rf "$W/r" "$W/f"; mkdir -p "$W/r/tools" "$W/r/images" "$W/r/port/local/disks/"{$A,$B} "$W/f/bin" "$W/f/blk" "$W/f/data/local/tmp" "$W/f/s"
  cp tools/slot-a.sh "$W/r/tools/"; D=$W/r/port/local/disks I=$W/r/images
  for p in boot_a vbmeta_system_a pvmfw_a vbmeta_system_b pvmfw_b; do head -c 8192 /dev/urandom > "$W/f/blk/$p"; done; head -c 4096 /dev/zero > "$W/f/blk/misc"
  cp "$W/f/blk/vbmeta_system_b" "$I/slot-b-vbmeta_system.img"; cp "$W/f/blk/pvmfw_b" "$I/slot-b-pvmfw.img"
  for i in one two stray; do head -c 8192 /dev/urandom > "$I/macos-boot_a-$i.img"; done
  (cd "$I" && shasum -a 256 ./*.img | sed 's# \./# #' > SHA256SUMS; printf 'macos-boot_a-one.img %s\nmacos-boot_a-two.img %s\n' $A $B > DISKS)
  echo /data/local/tmp/macos-root.img > "$D/$A/path"; printf '0 4096 8192 0x1\n' > "$D/$A/extents.txt"
  echo /data/local/tmp/$B.img > "$D/$B/path"; printf '0 40960 4096 0x1\n4096 20480 8192 0x1\n' > "$D/$B/extents.txt"
  cp "$D/$A/extents.txt" "$W/f/s/macos-root.img"; cp "$D/$B/extents.txt" "$W/f/s/$B.img"; echo _b > "$W/f/s/slot"
  cat > "$W/f/bin/adb" <<'S'
#!/bin/bash
case $1 in
  devices) echo "ABC device usb:1 model:TB323FU" ;;
  push) cp "$3" "$F$4" ;;
  kill-server|start-server|wait-for-device) ;;
  shell) shift; c=$*; case $c in "su -c '"*) c=${c#su -c \'}; c=${c%\'} ;; esac
    c=${c//\/dev\/block\/by-name\//$F/blk/}; c=${c//\/data\//$F/data/}; c=${c//\/proc\/sys\/vm\/drop_caches//dev/null}; PATH="$F/bin:$PATH" bash -c "$c" ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
S
  cat > "$W/f/bin/service" <<'S'
#!/bin/bash
case "$3 ${4:-} ${5:-}" in "7 i32 1") echo "Parcel(00000000 00000001 '....')" ;; "4  ") echo "Parcel(00000000 00000000 '....')" ;; *) echo "unexpected $*"; exit 1 ;; esac
S
  printf '#!/bin/bash\ncase $1 in sys.boot_completed) echo 1 ;; *) cat $F/s/slot ;; esac\n' > "$W/f/bin/getprop"; printf '#!/bin/bash\necho 0\n' > "$W/f/bin/id"
  printf '#!/bin/bash\n/usr/bin/stat -f %%z "$2"\n' > "$W/f/bin/blockdev"; printf '#!/bin/bash\nexec shasum -a 256 "$@"\n' > "$W/f/bin/sha256sum"
  printf '#!/bin/bash\nfor a; do case $a in if=*) i=${a#if=} ;; of=*) o=${a#of=} ;; esac; done; cat "$i" > "$o"\n' > "$W/f/bin/dd"
  printf '#!/bin/bash\n[ "$1" = extents ] && f=$F/s/${2##*/} && [ -f "$f" ] && { cat "$f"; echo total 1 >&2; }\n' > "$W/f/data/local/tmp/pinfile"
  chmod +x "$W/f/bin/"* "$W/f/data/local/tmp/pinfile"
}
run() { out=$(F="$W/f" PATH="$W/f/bin:$PATH" bash "$W/r/tools/slot-a.sh" "$@" 2>&1); rc=$?; }
ok() { if [ "$2" = 0 ]; then echo "ok    $1"; else echo "WRONG $1: rc $rc: $out"; bad=1; fi; }      # NAME CODE
stops() { run "${@:2}"; [ $rc != 0 ] && [[ $out == *STOP:* ]] && cmp -s "$W/f/blk/boot_a" "$W/f/s/boot_a"; ok "stops, nothing written: $1 (${out##*$'\n'})" $?; }
R=data/adb/start_macos
new; run check; [ $rc = 0 ]; ok "healthy tablet" $?
run install images/macos-boot_a-one.img
[ $rc = 0 ] && cmp -s "$W/f/blk/boot_a" "$I/macos-boot_a-one.img" && cmp -s "$W/f/blk/pvmfw_a" "$W/f/blk/pvmfw_b" && cmp -s "$W/f/blk/vbmeta_system_a" "$W/f/blk/vbmeta_system_b"; ok "an image of the first macOS" $?
[ "$(cat "$W/f/$R/file")" = /data/local/tmp/macos-root.img ] && cmp -s "$W/f/$R/extents.txt" "$D/$A/extents.txt" && [ "$(cat "$W/f/$R/boot_a.sha256")" = "$(shasum -a 256 < "$I/macos-boot_a-one.img" | cut -c1-64)" ]; ok "its record names the first file" $?
run install images/macos-boot_a-two.img
[ $rc = 0 ] && cmp -s "$W/f/blk/boot_a" "$I/macos-boot_a-two.img" && [ "$(cat "$W/f/$R/file")" = /data/local/tmp/$B.img ] && cmp -s "$W/f/$R/extents.txt" "$D/$B/extents.txt"; ok "an image of the second macOS, and its record names the second file" $?
fresh() { new; cp "$W/f/blk/boot_a" "$W/f/s/boot_a"; }
fresh; stops "an image that is in no list" install images/macos-boot_a-stray.img
fresh; echo "0 8192 8192 0x1" > "$W/f/s/macos-root.img"; stops "the first file has moved" install images/macos-boot_a-two.img
fresh; rm "$W/f/s/$B.img"; stops "the second file is gone" install images/macos-boot_a-one.img
fresh; rm "$W/f/s/macos-root.img" "$D/$A/extents.txt"; stops "nothing known and nothing there" install images/macos-boot_a-two.img
fresh; rm -r "$D/"*; stops "no macOS file known" check
fresh; echo _a > "$W/f/s/slot"; stops "Android in slot a" install images/macos-boot_a-one.img
fresh; echo x >> "$I/macos-boot_a-one.img"; stops "a damaged image" install images/macos-boot_a-one.img
fresh; echo x > "$W/f/blk/pvmfw_b"; stops "slot b has changed" install images/macos-boot_a-one.img
exit $bad
