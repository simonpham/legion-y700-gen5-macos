#!/bin/bash
# tools/pm4-probe/build.sh DRIVER_TREE MESA_TREE OUT_DIR   -> OUT_DIR/pm4_probe (Android) and OUT_DIR/lists (Mac)
# tools/pm4-probe/build.sh blit MESA_TREE OUT_DIR           -> OUT_DIR/blit_probe (Android): the kernel's own copy and turn commands
# tools/pm4-probe/build.sh cases DRIVER_TREE OUT_DIR ADDRESS -> OUT_DIR/clears.bin for that address (pm4_probe look prints it, plus 1 MiB for the lists)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
if [ "$1" = blit ]; then
    ndk=$(ls -d ~/Library/Android/sdk/ndk/*/ | tail -1); mkdir -p "$3"
    exec "$ndk"toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android35-clang++ -std=c++20 -O2 -Wall -Wextra -Wno-missing-field-initializers -static-libstdc++ \
        -D__user= -I"$2/src/freedreno/vulkan" -I"$here/../../port/src/UniXNU-baldur/package/adreno840" "$here/blit_probe.cpp" -o "$3/blit_probe"
fi
if [ "$1" = cases ]; then
    tree=$2; out=$(cd "$3" && pwd); base=$(($4))
    rm -rf "$out/batches"; mkdir -p "$out/batches"
    "$out/lists" table $((base + 1048576)) > "$out/table.txt"
    cp "$here/clears.rs" "$tree/rust/metal-plan/examples/zz_clears.rs"
    (cd "$tree" && cargo +1.98.0 run -q -p metal-plan --example zz_clears "$out/table.txt" "$out/batches")
    rm "$tree/rust/metal-plan/examples/zz_clears.rs"
    "$out/lists" emit "$out/table.txt" "$out/batches" "$out/body.bin"
    python3 -I -c 'import sys,struct; open(sys.argv[2],"wb").write(struct.pack("<Q",int(sys.argv[3]))+open(sys.argv[1],"rb").read())' "$out/body.bin" "$out/clears.bin" $base
    exit
fi
tree=$1; mesa=$2; mkdir -p "$3/o"; out=$(cd "$3" && pwd); ndk=$(ls -d ~/Library/Android/sdk/ndk/*/ | tail -1)
"$ndk"toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android35-clang -O2 -Wall -Wextra -Wno-missing-field-initializers -D__user= \
    -I"$mesa/src/freedreno/vulkan" "$here/pm4_probe.c" -o "$out/pm4_probe"
cd "$tree"
for f in cpp/pm4-a740/src/*.cpp cpp/pm4-a8xx/src/*.cpp cpp/pm4-a830/src/descriptors_a830.cpp "$here/lists.cpp"; do
    xcrun clang++ -std=c++20 -O1 -w -Ischema/include -Icpp/pm4-a740/include -Icpp/pm4-a8xx/include -Icpp/pm4-a740/src -Icpp/pm4-a830/include \
        -Icpp/pm4-a740/third_party/mesa-registers/generated -c "$f" -o "$out/o/$(basename "$f" .cpp).o" &
done; wait
xcrun clang++ "$out"/o/*.o -o "$out/lists"
