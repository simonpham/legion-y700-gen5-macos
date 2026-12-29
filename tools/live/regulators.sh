#!/bin/bash
# tools/live/regulators.sh   which regulators of the power chips on bus 0 are on in macOS now, beside Android's with its screen off
# (logs/power/android-dark/regulator_summary.txt). Read only, only regulators that are known to exist. Needs a test image (baldur-powerlab=1).
cd "$(dirname "$0")/../.." || exit 1
A=port/logs/power/android-dark/regulator_summary.txt
list=$(for chip in 1:pmh0101 3:pmh0110_d 5:pmh0110_f 6:pmh0110_g 8:pmh0110_i; do grep -oE "^ ${chip#*:}_(l|s)[0-9]+(_level)? " $A | tr -d ' ' | sort -u | while read -r n; do k=${n#${chip#*:}_}; k=${k%_level}; i=${k:1}
    if [ "${k:0:1}" = l ]; then p=$((0xc0 + i)); else p=$((0x9b + 3 * (i - 1))); fi; printf '%s %x\n' "$n" $((${chip%%:*} << 8 | p)); done; done)
{ echo 'while read -r name place; do v=""; for r in "4 2" "40 7" "8 1"; do sysctl -w "debug.baldur_powerlab=pmic $place $r" >/dev/null; v="$v $(sysctl -n debug.baldur_powerlab | head -1) |"; done; echo "$name $place |$v"; done <<LIST'; echo "$list"; echo LIST; } |
    perl -e 'alarm 100; exec @ARGV' tools/live/tablet.sh 'bash -s' | python3 -I -c '
import re,sys
android={}
for l in open(sys.argv[1]):
    m=re.match(r" (pm\w+) +(\d+) +\d+ +\d+ +(\w+) +(\d+)mV",l)
    if m: android[m.group(1)]=(int(m.group(2)),m.group(3),int(m.group(4)))
print("regulator            macOS                        Android")
for l in sys.stdin:
    f=[x.strip() for x in l.split("|")]; name=f[0].split()[0]
    try: b=[int(x,16) for x in f[2].split()]; status=int(f[3],16)
    except (ValueError,IndexError): print(name,l.strip()); continue
    mv=b[1]<<8|b[0]; on=bool(b[6]&0x80); a=android.get(name)
    print("%-20s %-4s %5u mV mode %02x status %02x   %s" % (name, "on" if on else "off", mv, b[5], status, "%s %s %u mV" % ("on " if a[0] else "off", a[1], a[2]) if a else "?") + ("      <== only macOS" if a and on and not a[0] and not name.endswith("level") else ""))
' $A
