#!/bin/bash
# tools/slot-a.sh against a pretended adb: nothing may be asked of Android before it has finished starting. usage: test/ready.sh [SLOT-A.SH]
set -u; cd "$(dirname "$0")/../.."; tool=${1:-tools/slot-a.sh}; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; bad=0; mkdir "$W/bin"
cat > "$W/bin/adb" <<'S'
#!/bin/bash
n=$(cat $PRETEND/slept)
case "$*" in
  "devices -l") echo "0123 device product:x model:TB323FU device:x";;
  "shell getprop sys.boot_completed") [ $n -ge $(cat $PRETEND/ready) ] && echo 1 || echo;;
  shell\ su*) echo "$n $*" >> $PRETEND/asked; case "$*" in *"echo yes"*) echo yes;; *) echo "Restarting into macOS";; esac;;
esac
S
printf '#!/bin/bash\necho $(($(cat $PRETEND/slept)+$1)) > $PRETEND/slept\n' > "$W/bin/sleep"; chmod +x "$W/bin/"*
try() {  # NAME READY_AFTER_SECONDS EXPECTED(starts|refuses)
  echo 0 > "$W/slept"; echo "$2" > "$W/ready"; : > "$W/asked"
  PRETEND=$W PATH="$W/bin:$PATH" bash "$tool" start > "$W/out" 2>&1; rc=$?
  early=$(awk -v r="$2" '$1<r' "$W/asked" | grep -c .); started=$(grep -c "start.sh start" "$W/asked")
  case $3 in starts) [ $rc = 0 ] && [ "$early" = 0 ] && [ "$started" = 1 ];; refuses) [ $rc != 0 ] && [ ! -s "$W/asked" ];; esac &&
    echo "ok    $1" || { echo "WRONG $1: rc $rc, asked too early $early times, started $started: $(tail -1 "$W/out")"; bad=1; }
}
try "Android is up" 0 starts
try "Android needs 40 s more" 40 starts
try "Android never finishes" 100000 refuses
exit $bad
