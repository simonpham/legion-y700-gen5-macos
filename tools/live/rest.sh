#!/bin/bash
# tools/live/rest.sh [lit|dark] [SECONDS]: how much every core rests by the chip's own count (needs an image with baldur-depth=1), what wakes it, by line and by name, and the
# watts. dark (the default) presses the power key first and waits 45 s; macOS is LOCKED afterwards. SECONDS (48) should be a multiple of 16, the battery's own rhythm.
# BUILD=N: the running image's build, for the names of the kernel's functions (logs/symbols/kernel-buildN).
here=$(cd "$(dirname "$0")" && pwd); symbols=$here/../../port/logs/symbols/kernel-build${BUILD:-none}
"$here/tablet.sh" "bash -s ${1:-dark} ${2:-48}" <<'ON' | python3 -I "$here/rest.py" $([ -e "$symbols" ] && echo "$symbols")
if [ $1 = dark ]; then
  case $(sysctl -n debug.baldur_screen) in lit) /Applications/Y700.app/Contents/MacOS/Y700 --tell BaldurPowerKey 100 >/dev/null 2>&1; sleep 45;; esac
fi
echo "screen: $(sysctl -n debug.baldur_screen)"
sysctl -n debug.baldur_woke debug.baldur_wakers >/dev/null 2>&1        # starts the counting
at() { echo "AT $(date +%s) $(sysctl -n debug.baldur_depth)"; echo "WOKE $(sysctl -n debug.baldur_woke 2>/dev/null)"; sysctl -n debug.baldur_wakers 2>/dev/null; echo END; }
at; n=0; sum=0; list=
while [ $n -lt $(( $2 / 16 )) ]; do sleep 16; d=$(sysctl -n debug.baldur_draw); list="$list $d"; sum=$((sum+d)); n=$((n+1)); done
at; echo "power:$list mW, mean $((sum/n)); battery $(ioreg -rn AppleSmartBattery | awk '/"Temperature"/ {print $NF/100; exit}') C"
ON
