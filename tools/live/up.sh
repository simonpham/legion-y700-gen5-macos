#!/bin/bash
# tools/live/up.sh: does the tablet's macOS answer to SSH, over the USB cable or over Wi-Fi? Says which way and exits 0, or exits 1 after a second or two.
cd "$(dirname "$0")" || exit 1; read -r -a to < ../../local/tablet-ssh; host=${to[$((${#to[@]} - 1))]#*@}
cable=$(./cable.sh) && nc -6 -z -G 1 "$cable" 22 2>/dev/null && { echo cable; exit 0; }
nc -z -G 1 "$host" 22 2>/dev/null && { echo Wi-Fi; exit 0; }
exit 1
