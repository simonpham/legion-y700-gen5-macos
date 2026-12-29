#!/bin/bash
# tools/live/pmicread.sh CHANNEL REG COUNT     registers of the power chips, read only, each word as most of seven readings have it (all hexadecimal)
# The observer channel's answer can be the one of the command before: the status is waited for. One reader at a time.
cd "$(dirname "$0")/../.." || exit 1
perl -e 'alarm 110; exec @ARGV' tools/live/tablet.sh "bash -s $*" <<'IN'
B() { sysctl -w "debug.baldur_powerlab=$1" >/dev/null; sysctl -n debug.baldur_powerlab; }
at=$((0xc4c0000 + 0x20 * 0x$1)); reg=$((0x$2)); count=$((0x$3))
once() {
    B "write $(printf %x $at) $(printf %x $((1 << 27 | $1 << 4 | 7)))" >/dev/null
    for w in 1 2 3 4 5 6; do s=$(B "read $(printf %x $((at + 8)))"); [ $((0x$s & 1)) = 1 ] && break; done
    a=$(B "read $(printf %x $((at + 0x18)))"); b=$(B "read $(printf %x $((at + 0x1c)))"); got="$a $b"
}
for ((r = reg; r < reg + count; r += 8)); do
    all=; for t in 1 2 3 4 5 6 7; do once $r; all="$all$got\n"; done
    set -- $(printf "$all" | sort | uniq -c | sort -rn | head -1); votes=$1; shift
    printf '%02x:' $r; for w in $1 $2; do printf ' %s %s %s %s' ${w:6:2} ${w:4:2} ${w:2:2} ${w:0:2}; done; echo "   $votes of 7"
done
IN
