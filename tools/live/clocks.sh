#!/bin/bash
# tools/live/clocks.sh LIST   which of the chip's clocks run in macOS now. LIST: lines of "OFFSET NAME ..." (hexadecimal, from Linux's gcc-kaanapali.c); prints
# those whose branch runs (bit 31 clear). Needs a test image (baldur-powerlab=1); only the global clock controller at 0x100000 is read, it is always on.
cd "$(dirname "$0")/../.." || exit 1
awk '{print $1, $2}' "$1" | { echo 'while read -r at name; do sysctl -w "debug.baldur_powerlab=read $(printf %x $((0x100000 + 0x$at)))" >/dev/null; v=$(sysctl -n debug.baldur_powerlab | head -1); [ $((0x$v >> 31)) = 0 ] && echo "$at $v $name"; done <<LIST'; cat; echo LIST; } | perl -e 'alarm 100; exec @ARGV' tools/live/tablet.sh 'bash -s'
