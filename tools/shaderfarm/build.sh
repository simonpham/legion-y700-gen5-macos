#!/bin/bash
# tools/shaderfarm/build.sh OUT [OBJS]: builds shaderfarm with the shader compiler of the last finished build in work/nm213 (tools/build-nm-bundle.sh).
# OBJS: another build's objects, to compare an older compiler. Runs on this Mac.
# PROGRAM=threads: builds threads.cpp instead, which compiles the same shaders on eight threads and compares the machine code.
# PROGRAM=joined: joined.cpp, which joins a vertex and a fragment shader as the driver does for a pipeline.
set -eu
out=$1; here=$(cd "$(dirname "$0")" && pwd); L=$here/../../port; cd "${NM_WORK:-$L/work/nm213}"; objs=${2:-objs}
SDK=$(xcrun --sdk macosx --show-sdk-path); B=build-mesa
eval "$(sed -n '/^MESA_LIBS="/,/"$/p' "$L/tools/build-nm-bundle.sh")"
libs=; for l in $MESA_LIBS; do libs="$libs $B/$l"; done
# shellcheck disable=SC2086
xcrun clang++ -target arm64e-apple-macos14.0 -isysroot "$SDK" -std=c++20 -O1 -Wall -Inm/cpp/air-to-nir/include "$here/${PROGRAM:-shaderfarm}.cpp" "$objs"/air_*.o $libs -lz -Wl,-dead_strip -o "$out"
