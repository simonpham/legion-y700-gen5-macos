#!/bin/bash
# tools/simdcopy/make.sh OUT [MKLIB]: builds simdcopy (arm64e, for the tablet, too) and copies.metallib into OUT
set -eu
here=$(cd "$(dirname "$0")" && pwd); out=$1; lib=${2:-$out/mklib}
[ -x "$lib" ] || xcrun clang -O1 -fobjc-arc -framework Foundation -framework Metal "$here/../shaderfarm/mklib.m" -o "$lib"
"$lib" "$here/copies.metal" "$out/copies.stand-in.metallib"; python3 -I "$here/rename.py" "$out/copies.stand-in.metallib" "$out/copies.metallib"; rm "$out/copies.stand-in.metallib"
xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -arch arm64 -mmacosx-version-min=26.0 -framework Foundation -framework Metal "$here/simdcopy.mm" -o "$out/simdcopy"; codesign -s - -f "$out/simdcopy" 2>/dev/null
