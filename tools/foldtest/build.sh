#!/bin/bash
# tools/foldtest/build.sh [TREE [OUT]]: builds foldtest against the Metal driver's compiler in TREE (default: the port's work/nm213/nm) and Mesa for this Mac.
# The first time it builds that Mesa into work/nm213/hostmesa (about two minutes; needs meson: `python3 -m venv V && V/bin/pip install meson mako pyyaml packaging`,
# then MESON=V/bin/meson). Prints where foldtest is.
set -eu
here=$(cd "$(dirname "$0")" && pwd); port=$(cd "$here/../../port" && pwd); work=$port/work/nm213; tree=${1:-$work/nm}; out=${2:-$work/foldtest}
mesa=$work/mesa; host=${HOSTMESA:-$work/hostmesa}; sdk=$(xcrun --sdk macosx --show-sdk-path); mkdir -p "$out"
if [ ! -f "$host/src/compiler/nir/libnir.a" ]; then
    # Python may run under Rosetta, and then meson takes this Mac for an Intel one: say what to build for.
    cross=$out/cross.ini; t="'-target', 'arm64-apple-macos27.0', '-isysroot', '$sdk'"
    printf "[binaries]\nc = ['xcrun', 'clang', %s]\ncpp = ['xcrun', 'clang++', %s]\nobjc = ['xcrun', 'clang', %s]\nar = ['xcrun', 'ar']\nstrip = ['xcrun', 'strip']\n[host_machine]\nsystem = 'darwin'\ncpu_family = 'aarch64'\ncpu = 'arm64'\nendian = 'little'\n" "$t" "$t" "$t" > "$cross"
    "${MESON:-meson}" setup "$host" "$mesa" --cross-file "$cross" --buildtype release -Db_ndebug=if-release -Dtools=freedreno -Dgallium-drivers= -Dvulkan-drivers= -Dplatforms= -Dglx=disabled \
        -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Dllvm=disabled -Dzstd=disabled -Dxmlconfig=disabled -Dfreedreno-kmds= -Dvideo-codecs= > "$out/mesa.log"
    ninja -C "$host" src/freedreno/ir3/libfreedreno_ir3.a src/freedreno/isa/libir3encode.a src/freedreno/isa/libir3decode.a src/freedreno/common/libfreedreno_common.a src/compiler/nir/libnir.a >> "$out/mesa.log"
fi
flags=(-arch arm64 -mmacosx-version-min=27.0 -std=c++20 -O2 -DNDEBUG -fno-exceptions -fno-rtti '-DNM_ICELAND_BUILD_TAG="aaaaaaaaaaaa"' -DHAVE_FUNC_ATTRIBUTE_PACKED=1 -DNM_AIR_HAS_MESA=1 -DUTIL_ARCH_LITTLE_ENDIAN=1
    -DUTIL_ARCH_BIG_ENDIAN=0 -DHAVE_PTHREAD=1 -DHAVE_TIMESPEC_GET=1 -DHAVE_STRUCT_TIMESPEC=1 -I"$tree/schema/include" -I"$tree/cpp/air-to-nir/include" -I"$tree/cpp/air-to-nir/src")
for d in include src src/compiler src/compiler/nir src/freedreno src/freedreno/common src/freedreno/ir3; do flags+=(-isystem "$mesa/$d"); done
for d in src src/compiler src/compiler/nir src/freedreno/ir3 src/freedreno/isa; do flags+=(-isystem "$host/$d"); done
objects=(); jobs=()
for f in mtlb_parser bitcode_reader air_metadata air_to_nir ir3_pipeline air_to_nir_cabi air_cache; do objects+=("$out/$f.o"); clang++ "${flags[@]}" -c "$tree/cpp/air-to-nir/src/$f.cpp" -o "$out/$f.o" & jobs+=($!); done
for j in "${jobs[@]}"; do wait "$j"; done
libs=(); for l in freedreno/ir3/libfreedreno_ir3 freedreno/isa/libir3encode freedreno/isa/libir3decode freedreno/common/libfreedreno_common compiler/nir/libnir compiler/isaspec/libisaspec compiler/libcompiler util/libmesa_util \
    c11/impl/libmesa_util_c11 util/libmesa_util_simd util/blake3/libblake3; do libs+=("$host/src/$l.a"); done
clang++ "${flags[@]}" -fobjc-arc -framework Metal -framework Foundation "$here/foldtest.mm" "${objects[@]}" "${libs[@]}" -lz -o "$out/foldtest"; echo "$out/foldtest"
