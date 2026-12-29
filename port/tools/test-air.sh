#!/bin/bash
# tools/test-air.sh OUT [OBJS]: builds the shader compiler's own unit tests (test_air_v6_unit.cpp) as a program for the tablet, because the Mesa libraries of
# tools/build-nm-bundle.sh exist for arm64e only. OBJS: another build's objects, to see the tests fail with an older compiler. Copy OUT to the tablet and run it there:
# it ends with "ALL ... PASSED" or names what failed. Needs a finished build in work/nm213.
set -eu
out=$1; L=$(cd "$(dirname "$0")/.." && pwd); cd "${NM_WORK:-$L/work/nm213}"; objs=${2:-objs}
SDK_PATH=$(xcrun --sdk macosx --show-sdk-path); N=nm; M=mesa; B=build-mesa
eval "$(sed -n '/^MESA_LIBS="/,/"$/p' "$L/tools/build-nm-bundle.sh")"
libs=; for l in $MESA_LIBS; do libs="$libs $B/$l"; done
# shellcheck disable=SC2086
xcrun clang++ -target arm64e-apple-macos27.0 -isysroot "$SDK_PATH" -std=c++20 -O1 -w "-DNM_ICELAND_BUILD_TAG=\"$(cat build-tag.txt)\"" \
  -DHAVE_FUNC_ATTRIBUTE_PACKED=1 -DNM_AIR_HAS_MESA=1 -DUTIL_ARCH_LITTLE_ENDIAN=1 -DUTIL_ARCH_BIG_ENDIAN=0 -DHAVE_PTHREAD=1 -DHAVE_TIMESPEC_GET=1 -DHAVE_STRUCT_TIMESPEC=1 \
  -I$N/cpp/air-to-nir/include -I$N/cpp/air-to-nir/src -isystem $M/include -isystem $M/src -isystem $M/src/compiler -isystem $M/src/compiler/nir -isystem $M/src/freedreno \
  -isystem $M/src/freedreno/common -isystem $M/src/freedreno/ir3 -isystem $B/src -isystem $B/src/compiler -isystem $B/src/compiler/nir -isystem $B/src/freedreno/ir3 \
  -isystem $B/src/freedreno/isa $N/cpp/air-to-nir/tests/test_air_v6_unit.cpp "$objs"/air_*.o $libs -lz -Wl,-dead_strip -o "$out"
echo "$out: $(stat -f %z "$out") bytes"
