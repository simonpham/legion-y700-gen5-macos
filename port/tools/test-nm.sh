#!/bin/bash
# tools/test-nm.sh [TREE]: the Metal driver's own tests on this Mac, without a tablet (a stand-in for the kernel driver). TREE: default work/nm213/nm, as
# tools/build-nm-bundle.sh leaves it with our patches. About a minute; ends with "exit 0" when all passed.
set -u
here=$(cd "$(dirname "$0")/.." && pwd); tree=${1:-$here/work/nm213/nm}
command -v rustup > /dev/null || export PATH=$(brew --prefix rustup)/bin:$PATH
PATH=$(dirname "$(rustup which --toolchain 1.98.0 cargo)"):$PATH; export PATH
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$tree/target} CPLUS_INCLUDE_PATH=$here/src/UniXNU-baldur/package/adreno840 OBJCPLUS_INCLUDE_PATH=$here/src/UniXNU-baldur/package/adreno840
bad() { code=1; failed="$failed $1;"; }; failed=
air=$tree/cpp/air-to-nir; out=$(mktemp -d "${TMPDIR:-/tmp}/nm-tests.XXXXXX"); trap 'rm -r "$out"' EXIT; code=0; libs=/System/Library
# The shader's key on macOS's own libraries. The compiler itself is not linked: this test never calls it.
clang++ -std=c++20 -O2 -Wall -Wextra -Wno-missing-field-initializers -DNM_ICELAND_BUILD_TAG='"aaaaaaaaaaaa"' -I "$air/include" -I "$air/src" "$here/tools/nm-tests/shader_index.cpp" \
  "$air"/src/{air_cache,mtlb_parser,bitcode_reader,air_metadata,air_to_nir_cabi}.cpp -Wl,-undefined,dynamic_lookup -o "$out/shader_index" &&
  "$out/shader_index" $libs/PrivateFrameworks/{CoreMaterial3D,HDRProcessing}.framework/Versions/A/Resources/default.metallib $libs/Frameworks/ImageIO.framework/Versions/A/Resources/default.metallib || bad "shader keys"
"$here/tools/nm-tag.sh" --test || bad "tag"
# What the driver writes for the chip, in every kind of pass.
bash "$here/tools/nm-tests/drawing.sh" "$tree" || bad "drawing"
# How a program's branches are laid out, on random graphs.
clang++ -std=c++20 -O2 -Wall -Wextra -fsanitize=address,undefined -I "$air/src" "$air/tests/test_structured_cfg.cpp" -o "$out/structured_cfg" && "$out/structured_cfg" || bad "branches"
# Old stores and line numbers in shaders.
bash "$here/tools/nm-tests/air-records/run.sh" "$tree" || bad "old stores"
# The rules that live in a file of their own (nm_*.h).
for t in "$tree"/objc/NativeAdrenoMetalV2/tests/nm_*_test.cpp; do clang++ -std=c++20 -O2 -Wall -Wextra "$t" -o "$out/rule" && "$out/rule" || bad "$(basename "$t")"; done
# The driver itself, as the stand-in's own chip (an Adreno 740) and as the tablet's (840): some tests run on one of them only. The first run also tests
# the compiler's old order (nm-par=0), the second one what a program gets without any switch.
cd "$tree" || exit 1
NM_V2_MOCK_DEVICE=a840 python3 -I tools/run_objc_tests.py > "$out/a840.txt" 2>&1 & as840=$!
NATIVE_METAL_PAR_COMPILE=0 python3 -I tools/run_objc_tests.py || bad "driver as 740"
wait $as840 || bad "driver as 840"; echo "== as the Adreno 840"; tail -40 "$out/a840.txt"; echo "exit $code${failed:+, failed:$failed}"; exit $code
