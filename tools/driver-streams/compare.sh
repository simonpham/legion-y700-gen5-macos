#!/bin/bash
# compare.sh OLD_TREE NEW_TREE: does the new Metal driver give the graphics chip the same commands as the old one?
# Builds the old driver's rule test (a8xx_perf_rules_test) against both emitters, runs every mode with its settings and compares a number of each stream.
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); old=$(cd "$1" && pwd); new=$(cd "$2" && pwd); W=$(mktemp -d); T=$old/cpp/pm4-a8xx/tests/a8xx_perf_rules_test.cpp
build() {   # TREE NAME
    cd "$1"; mkdir -p "$W/$2.o"
    local f flags="-std=c++20 -O1 -w -Ischema/include -Icpp/pm4-a740/include -Icpp/pm4-a8xx/include -Icpp/pm4-a740/src -Icpp/pm4-a830/include -Icpp/pm4-a740/third_party/mesa-registers/generated"
    for f in cpp/pm4-a740/src/*.cpp cpp/pm4-a8xx/src/*.cpp cpp/pm4-a830/src/descriptors_a830.cpp; do xcrun clang++ $flags -c "$f" -o "$W/$2.o/$(basename "$f" .cpp).o" & done
    xcrun clang++ $flags -include "$H/stream.h" -c "$T" -o "$W/$2.o/test.o" & wait
    xcrun clang++ "$W/$2.o"/*.o -o "$W/$2"
    bash "$H/modes.sh" "$W/$2" "$W/$2.out"
}
(build "$old" old); (build "$new" new); bad=0
for f in "$W"/old.out/*.txt; do cmp -s <(grep STREAM "$f") <(grep STREAM "$W/new.out/$(basename "$f")") || { echo "differs: $(basename "$f" .txt)"; bad=1; }; done
echo "$(cat "$W"/old.out/*.txt | grep -c STREAM) streams compared, $([ $bad = 0 ] && echo "all the same" || echo "some differ"); $W"
exit $bad
