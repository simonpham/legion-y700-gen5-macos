#!/bin/bash
# AirDrop's pairing codes: the start-up script turns them off once, and leaves alone what somebody has chosen.
. "$(dirname "$0")/tune_stand.sh"
file="$tmp/prefs/_Library_Preferences_com.apple.Sharing.PINPairingAirDrop"
P=$tmp sh "$tmp/tune.sh"
[ "$(cat "$file" 2>/dev/null)" = "-bool false" ] || { echo "FAIL: the first start does not turn the pairing codes off"; exit 1; }
echo "-bool true" > "$file"; P=$tmp sh "$tmp/tune.sh"
[ "$(cat "$file")" = "-bool true" ] || { echo "FAIL: a later start undoes the owner's choice"; exit 1; }
echo "tune.sh, AirDrop's pairing codes: ok"
