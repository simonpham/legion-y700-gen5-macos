#!/bin/bash
# tools/live/tablet.sh COMMAND...: run a command in the tablet's macOS over SSH (System Settings, Sharing, Remote Login): over the USB cable when the network
# there is on (tools/live/cable.sh), otherwise over Wi-Fi. WAY=wifi: only over Wi-Fi.
# The connection's options are in local/tablet-ssh, which stays off GitHub: one line such as  -i KEY -o UserKnownHostsFile=FILE USER@ADDRESS
set -eu
read -r -a to < "$(dirname "$0")/../../local/tablet-ssh"
options=(); while [ "${1:-}" = -o ]; do options+=(-o "$2"); shift 2; done
last=$((${#to[@]} - 1)); who=${to[$last]%@*}; host=${to[$last]#*@}
if [ "${WAY:-}" != wifi ] && cable=$("$(dirname "$0")/cable.sh") && nc -6 -z -G 1 "$cable" 22 2>/dev/null; then
    options+=(-o "HostKeyAlias=$host"); to[$last]=$who@$cable       # the same tablet, so the same key
fi
exec ssh -o BatchMode=yes -o ConnectTimeout=5 ${options[@]+"${options[@]}"} "${to[@]}" "$@"
