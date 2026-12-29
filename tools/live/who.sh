#!/bin/bash
# tools/live/who.sh [SECONDS]   what wakes the tablet's cores (a test image with baldur-powerlab=1): interrupts and kernel threads, a second.
cd "$(dirname "$0")/../.." || exit 1
perl -e 'alarm 100; exec @ARGV' tools/live/tablet.sh "ask() { sysctl -w \"debug.baldur_powerlab=\$1\" >/dev/null; }; ask wakes; ask threads; sleep ${1:-10}
ask wakes; echo '== interrupts'; sysctl -n debug.baldur_powerlab; ask threads; echo '== kernel threads'; sysctl -n debug.baldur_powerlab
echo '== programs (idle wake-ups, last column, two looks)'; top -l 2 -s 5 -n 14 -o idlew -stats pid,command,cpu,idlew | tail -14"
