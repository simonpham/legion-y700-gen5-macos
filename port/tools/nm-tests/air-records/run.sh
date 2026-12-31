#!/bin/bash
# run.sh TREE: the shader reader of a NativeMetal tree on old stores and debug records, made up and from Metal's own compiler. See README.md.
set -eu
here=$(cd "$(dirname "$0")" && pwd); tree=$1; air=$tree/cpp/air-to-nir; out=$(mktemp -d "${TMPDIR:-/tmp}/air-records.XXXXXX"); trap 'rm -r "$out"' EXIT
python3 -I "$here/test.py" "$tree" &
made=$!
clang++ -std=c++17 -O1 -I "$air/include" "$here/reader.cpp" "$air"/src/{bitcode_reader,mtlb_parser,air_metadata}.cpp -o "$out/reader"
clang -O1 -fobjc-arc -framework Foundation -framework Metal "$here/debugging.m" -o "$out/debugging"
"$out/debugging" "$here/stages.metal" "$out/plain.metallib" plain; "$out/debugging" "$here/stages.metal" "$out/lines.metallib"
"$out/reader" "$out/plain.metallib" > "$out/plain.txt"; "$out/reader" "$out/lines.metallib" > "$out/lines.txt"
! cmp -s "$out/plain.metallib" "$out/lines.metallib" || { echo "Metal gave no line numbers: nothing is tested"; exit 1; }
cmp "$out/plain.txt" "$out/lines.txt"; wait $made; echo "air-records: the same instructions with and without line numbers"
