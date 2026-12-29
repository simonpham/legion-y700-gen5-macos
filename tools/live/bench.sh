#!/bin/bash
# tools/live/bench.sh "COMMAND" ...   the power bench of a test image (baldur-powerlab=1, BaldurPowerLab.cpp): each command and its answer.
cd "$(dirname "$0")/../.." || exit 1
for c in "$@"; do echo "sysctl -w 'debug.baldur_powerlab=$c' >/dev/null; echo '> $c'; sysctl -n debug.baldur_powerlab"; done | perl -e 'alarm 60; exec @ARGV' tools/live/tablet.sh 'bash -s'
