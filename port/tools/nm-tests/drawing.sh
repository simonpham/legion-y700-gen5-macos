#!/bin/bash
# tools/nm-tests/drawing.sh TREE: the Metal driver's code that writes the chip's commands, tested on this Mac by its own a8xx_perf_rules_test in every mode that needs
# no switch. About a quarter of a minute; names what failed.
set -u
n=$1; out=$(mktemp -d "${TMPDIR:-/tmp}/nm-drawing.XXXXXX"); trap 'rm -r "$out"' EXIT
inc="-I$n/schema/include -I$n/cpp/pm4-a740/include -I$n/cpp/pm4-a740/third_party/mesa-registers/generated -I$n/cpp/pm4-a8xx/include -I$n/cpp/pm4-a830/include"
{ for f in "$n"/cpp/pm4-a740/src/*.cpp; do echo "$f $out/a7_$(basename "$f" .cpp).o"; done; for f in "$n"/cpp/pm4-a8xx/src/*.cpp; do echo "$f $out/a8_$(basename "$f" .cpp).o"; done
  echo "$n/cpp/pm4-a830/src/descriptors_a830.cpp $out/d830.o"; echo "$n/cpp/pm4-a8xx/tests/a8xx_perf_rules_test.cpp $out/test.o"; } |
  xargs -P 6 -L 1 bash -c 'clang++ -std=c++20 -O1 -w '"$inc"' -c "$0" -o "$1"' || { echo "drawing: does not compile"; exit 1; }
clang++ "$out"/*.o -o "$out/test" || exit 1
modes="on b2t onetile-on binvs-off bits bytes bsafe-off ccuguard-on ccukeep-on cleanonly-on compvsc-on copies ds-clear dsmips dsres-on fastsub-on fewdraw-on fsync-on genclear-off gmemlrz-on msaalrz hazard-on
  layout learn-off lrzdir-off narrow-on passdraws-off perfctr-on present-on prof-off prof-on profext-off raster rows scoped-on steps ubwc-mip-on unmrt-on views vsc-on"
echo $modes | tr ' ' '\n' | xargs -P 6 -I % bash -c '"$0/test" % > "$0/%.txt" 2>&1 || { echo "drawing: % FAILED"; grep FAIL "$0/%.txt" | cut -c1-250; touch "$0/bad"; }' "$out"
[ ! -e "$out/bad" ] && echo "drawing: all $(echo $modes | wc -w | tr -d ' ') modes passed"
