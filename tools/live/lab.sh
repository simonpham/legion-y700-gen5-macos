#!/bin/bash
# tools/live/lab.sh 'COMMAND'...   asks the power lab of the running macOS, one command after the other, and prints its answers. Only a test image has it
# (baldur-powerlab=1). A wrong address stops the tablet: what may be read is in docs/baldur-sleep.md and BACKLOG 44.
cd "$(dirname "$0")/../.." || exit 1
[ $# -gt 0 ] || { sed -n 2,3p "$0"; exit 2; }
{ for command in "$@"; do printf 'sysctl -w debug.baldur_powerlab=%q >/dev/null; sysctl -n debug.baldur_powerlab\n' "$command"; done; } | perl -e 'alarm 30; exec @ARGV' tools/live/tablet.sh 'bash -s'
