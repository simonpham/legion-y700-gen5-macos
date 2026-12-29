#!/bin/bash
# Pack the KernelSU module. usage: build.sh  -> start-macos/start-macos.zip
# First, with the Android NDK: aarch64-linux-android35-clang -O2 -static -o tools/slot-a-once tools/slot-a-once.c (pinfile: see the port's tools)
set -euo pipefail; cd "$(dirname "$0")"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp module/* ../tools/slot-a-once ../port/tools/pinfile "$W/"
rm -f start-macos.zip; (cd "$W" && zip -q -X -r - .) > start-macos.zip; unzip -l start-macos.zip | tail -n +4
