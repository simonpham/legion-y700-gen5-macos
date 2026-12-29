#!/bin/bash
# With the Android NDK: tools/ubwc-probe/build.sh OUT_DIR   -> OUT_DIR/ubwc_probe
set -eu
here=$(cd "$(dirname "$0")" && pwd); out=$(cd "$1" && pwd); ndk=$(ls -d ~/Library/Android/sdk/ndk/*/ | tail -1)
for s in full.vert noise.frag read.comp; do "$ndk"shader-tools/darwin-x86_64/glslc -O --target-env=vulkan1.3 -mfmt=c "$here/$s" -o "$out/$s.inc"; done
"$ndk"toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android35-clang -O2 -Wall -Wextra -Wno-missing-field-initializers -I"$out" "$here/ubwc_probe.c" -o "$out/ubwc_probe" -lvulkan -lm
