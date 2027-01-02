#!/bin/bash
# Runs module/start.sh on the Mac against a pretended tablet, one fault at a time. usage: test/run.sh
set -u; cd "$(dirname "$0")/.."; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; bad=0
disks() {  # BOOT_A BOOT_B: where the two lie. Android gives its disks their letters anew at every start
  rm -f "$W/t/dev/"* "$W/t/blk/boot_"*; echo mac > "$W/t/dev/$1"; echo android > "$W/t/dev/$2"; ln -s "../dev/$1" "$W/t/blk/boot_a"; ln -s "../dev/$2" "$W/t/blk/boot_b"
}
new() {  # a healthy tablet; state in $W/s
  rm -rf "$W/t"; mkdir -p "$W/t/rec" "$W/t/bin" "$W/t/blk" "$W/t/mod" "$W/t/s"; cp module/start.sh "$W/t/mod/"
  echo 1 > "$W/t/s/active"; echo 1 > "$W/t/s/good"; echo 0 > "$W/t/s/merge"; echo _b > "$W/t/s/slot"; echo 0 > "$W/t/s/uid"; echo no > "$W/t/s/once"
  : > "$W/t/s/refuse"; mkdir "$W/t/dev"; disks sdd12 sdd54; for p in vbmeta_system pvmfw; do echo $p | tee "$W/t/blk/${p}_a" > "$W/t/blk/${p}_b"; done
  head -c 4096 /dev/zero > "$W/t/blk/misc"
  shasum -a 256 "$W/t/blk/boot_a" > "$W/t/rec/boot_a.sha256"; printf '0 100 200 0x1\n200 900 50 0x1\n' > "$W/t/rec/extents.txt"; cp "$W/t/rec/extents.txt" "$W/t/s/extents"; echo /data/local/tmp/macos.img > "$W/t/rec/file"
  cat > "$W/t/bin/service" <<'S'
#!/bin/bash
s=$T/s; a="$3 ${4:-} ${5:-}"
r() { printf 'Result: Parcel(\t00000000 %08x   ........)\n' "$1"; }
case $a in "1 "*) r "$(cat $s/active)";; "4 "*) r "$(cat $s/merge)";; "7 i32 1") r "$(cat $s/good)";;
"9 i32 0") grep -q set-a $s/refuse || echo 0 > $s/active; echo "Result: Parcel(00000000)";; "9 i32 1") grep -q set-b $s/refuse || { echo 1 > $s/active; echo no > $s/once; }; echo "Result: Parcel(00000000)";; *) echo "UNEXPECTED $a"; echo "$a" >> $s/unexpected;; esac
S
  printf '#!/bin/bash\ncase $1 in sys.boot_completed) cat $T/s/started;; *) cat $T/s/slot;; esac\n' > "$W/t/bin/getprop"; echo 1 > "$W/t/s/started"; printf '#!/bin/bash\ncat $T/s/uid\n' > "$W/t/bin/id"; printf '#!/bin/bash\nshasum -a 256 "$@"\n' > "$W/t/bin/sha256sum"
  echo "/dev/block/dm-65 /data f2fs rw,lazytime 0 0" > "$W/t/s/mounts"; echo "tmpfs /data_mirror tmpfs rw,nosuid 0 0" >> "$W/t/s/mounts"; : > "$W/t/s/sysrq"
  printf '#!/bin/bash\necho sync >> $T/s/sysrq\n' > "$W/t/bin/sync"
  cat > "$W/t/bin/sleep" <<'S'
#!/bin/bash
# Time passes: the kernel does what the keys asked for. u: read-only. b: the reset, nothing runs after it.
s=$T/s
grep -qx u $s/sysrq && ! grep -q read-only $s/refuse && sed -i '' '1s/ rw,/ ro,/' $s/mounts
grep -qx b $s/sysrq && ! grep -q reset $s/refuse && { grep -q '^/.* rw,' $s/mounts && echo writable > $s/reset || echo clean > $s/reset; kill -9 $PPID; }
exit 0
S
  printf '#!/bin/bash\necho yes > $T/s/rebooted\n' | tee "$W/t/bin/svc" > "$W/t/bin/reboot"
  printf '#!/bin/bash\n[ "$1 $2" = "extents /data/local/tmp/macos.img" ] && cat $T/s/extents; echo total 250\n' > "$W/t/mod/pinfile"
  cat > "$W/t/mod/slot-a-once" <<'S'
#!/bin/bash
a=$(readlink $T/blk/boot_a); case ${1##*/} in "$(basename $a | tr -d 0-9)") ;; *) echo "boot_b (-1) or boot_a (-1) not found!"; exit 1 ;; esac
if [ "${2:-}" = --dry ]; then grep -q dry $T/s/refuse && { echo REFUSING; exit 2; }; echo "DRY RUN OK (no writes)."; else grep -q once $T/s/refuse && { echo "write GPT: error"; exit 1; }; echo yes > $T/s/once; echo "SET_TRIES1_OK!"; fi
S
  chmod +x "$W/t/bin/"* "$W/t/mod/"*
}
try() {  # NAME EXPECTED(clean|writable: reset with /data like that | ordinary: Android's own restart | stop) [active slot expected]
  out=$(T="$W/t" REC="$W/t/rec" BLK="$W/t/blk" SYSRQ="$W/t/s/sysrq" MOUNTS="$W/t/s/mounts" PATH="$W/t/bin:$PATH" /bin/dash "$W/t/mod/start.sh" start 2>&1); rc=$?
  re=no; [ -e "$W/t/s/rebooted" ] && re=ordinary; [ -e "$W/t/s/reset" ] && re=$re-$(cat "$W/t/s/reset"); re=${re#no-}; act=$(cat "$W/t/s/active"); once=$(cat "$W/t/s/once")
  [ $re = no ] || [ "$(head -n 1 "$W/t/s/sysrq")" = sync ] || re="$re, not written out first"
  if [ "$2" != stop ]; then ok=$([ "$re" = "$2" ] && [ $act = 0 ] && [ $once = yes ] && echo 1); else ok=$([ $rc != 0 ] && [ $re = no ] && [ $act = "${3:-1}" ] && echo 1); fi
  [ -e "$W/t/s/unexpected" ] && ok=
  [ "$ok" = 1 ] && echo "ok    $1: ${out##*$'\n'}" || { echo "WRONG $1: rc $rc reboot $re active $act once $once: $out"; bad=1; }
}
s() { echo "$2" > "$W/t/s/$1"; }
new; try "healthy tablet" clean
new; s refuse read-only; try "/data stays writable" writable
new; s refuse reset; try "no reset by the kernel" ordinary
new; disks sde12 sde54; try "the disks in another order" clean
new; disks sda1 sda2; try "one digit" clean
new; disks sdd12 sde54; try "the slots on two disks" stop
new; rm "$W/t/blk/boot_b"; try "no slot b" stop
new; s uid 2000; try "no root" stop
new; s slot _a; try "Android on slot a" stop
new; s good 0; try "slot b not good" stop
new; s merge 2; try "update being merged" stop
new; { printf boot-recovery; head -c 51 /dev/zero; printf 'recovery\n--prompt_and_wipe_data\n'; } > "$W/t/blk/misc"; try "recovery asked for" stop
new; { printf boot-recovery; head -c 19 /dev/zero; } > "$W/t/blk/misc"; try "recovery asked for, no reason given" stop
new; { printf '0000000\0overy'; head -c 51 /dev/zero; printf 'recovery\n--prompt_and_wipe_data\n'; } > "$W/t/blk/misc"; try "a request the boot loader has wiped" clean
new; { printf 'ffbm-00\0'; head -c 24 /dev/zero; } > "$W/t/blk/misc"; try "factory test asked for" stop
new; s started ""; try "Android still starting" stop
new; { head -c 64 /dev/zero; echo old; } > "$W/t/blk/misc"; try "a request already answered" clean
new; rm "$W/t/blk/misc"; try "misc not readable" stop
new; echo x > "$W/t/blk/vbmeta_system_a"; try "other vbmeta_system" stop
new; echo x > "$W/t/blk/pvmfw_b"; try "other pvmfw" stop
new; rm "$W/t/blk/pvmfw_a" "$W/t/blk/pvmfw_b"; try "partitions not readable" stop
new; echo x > "$W/t/blk/boot_a"; try "other boot_a" stop
new; rm "$W/t/rec/boot_a.sha256"; try "no image recorded" stop
new; echo "0 100 250 0x1" > "$W/t/s/extents"; try "macOS file moved" stop
new; : > "$W/t/s/extents"; try "macOS file gone" stop
new; rm "$W/t/rec/extents.txt"; try "no position recorded" stop
new; rm "$W/t/rec/file"; try "no macOS file recorded" stop
new; echo /data/local/tmp/other.img > "$W/t/rec/file"; try "the record names another file" stop
new; s refuse set-a; try "slot a refused" stop
new; s refuse dry; try "one-try check refused" stop
new; s refuse once; try "one try not written" stop
new; s refuse "once set-b"; try "and no way back to b" stop 0
exit $bad
