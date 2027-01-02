#!/bin/bash
# tools/live/cable.sh [on|off]: the network over the USB cable between this Mac and the tablet's macOS (port docs/baldur-usb.md, "The port as a device").
# Without a word: prints the tablet's address on it, such as fe80::1%en12, or fails. on, off: turns it on and off, over whatever way there is.
# The Mac's interface is found by the name that our driver gives the device (gadget/UsbDescriptors.h). The cable has two ends, so the tablet is whoever else answers
# there; that it is this tablet, its SSH key says (tablet.sh). Not by hardware addresses: macOS hides those from some programs (seen 1 January 2027).
address() {
    for i in $(ioreg -r -n "baldur macOS debug" -l -w0 | sed -n 's/.*"BSD Name" = "\(en[0-9]*\)".*/\1/p'); do
        own=$(ifconfig "$i" | awk '$1 == "inet6" && $2 ~ /^fe80/ {print $2; exit}')
        for _ in 1 2 3; do
            a=$(ping6 -c 2 -i 0.3 "ff02::1%$i" 2>/dev/null | awk -v own="$own" '/ bytes from fe80/ {sub(/,$/, "", $4); if ($4 != own) {print $4; exit}}')
            [ -n "$a" ] && { echo "$a"; return 0; }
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
