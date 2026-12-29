#!/bin/bash
# tools/live/cable.sh [on|off]: the network over the USB cable between this Mac and the tablet's macOS (port docs/baldur-usb.md, "The port as a device").
# Without a word: prints the tablet's address on it, such as fe80::1%en12, or fails. on, off: turns it on and off, over whatever way there is.
# The Mac at this end is found by the address our driver gives it, the tablet by its own (gadget/UsbDescriptors.h); both are made up and always the same.
here=02:50:49:41:4e:3; there=2:50:49:41:4e:2
address() {
    for i in $(ifconfig -lu); do
        case $i in en*) ;; *) continue;; esac
        ifconfig "$i" | grep -q "ether 02:50:49:41:4e:0${here##*:}" || continue
        for _ in 1 2 3; do
            a=$(ndp -an | awk -v m=$there -v i="%$i" '$2 == m && index($1, i) {print $1; exit}'); [ -n "$a" ] && { echo "$a"; return 0; }
            ping6 -c 2 -i 0.3 "ff02::1%$i" >/dev/null 2>&1
        done
    done
    return 1
}
case ${1:-} in
    '') address;;
    on) "$(dirname "$0")/tablet.sh" 'sysctl debug.baldur_usb_role=1' >/dev/null || exit 1
        for _ in $(seq 20); do address && exit 0; sleep 0.5; done
        echo "no network over the cable: is it in the bottom port, and has this Mac allowed the accessory?" >&2; exit 1;;
    off) "$(dirname "$0")/tablet.sh" 'sysctl debug.baldur_usb_role=0' >/dev/null;;
    *) sed -n '2,3p' "$0" >&2; exit 2;;
esac
