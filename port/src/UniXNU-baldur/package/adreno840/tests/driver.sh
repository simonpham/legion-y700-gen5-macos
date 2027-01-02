#!/bin/bash
# driver.sh TEST: TEST.cpp over the driver's own sources (drivers/Adreno740) on the Mac, with NativeAdrenoSubmit.cpp and NativeAdrenoMemory.cpp as
# scripts/baldur_adreno_submit.py and baldur_adreno_memory.py make them and this board's NativeAdrenoRing.cpp: gpu_turn_driver, gpu_copy_driver, gpu_hang_driver,
# gpu_program_pages. Needs the UniXNU checkout beside this one.
set -eu
here=$(cd "$(dirname "$0")" && pwd); board=$(cd "$here/../../.." && pwd); unixnu=$(cd "$board/../UniXNU" && pwd); driver=$unixnu/drivers/Adreno740
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
python3 -I "$here/driver_fixture.py" "$out" "$driver" "$unixnu/kits"
python3 -I "$board/scripts/baldur_adreno_submit.py" "$driver/NativeAdrenoSubmit.cpp" "$out/NativeAdrenoSubmit.cpp"
python3 -I "$board/scripts/baldur_adreno_memory.py" "$driver/NativeAdrenoMemory.cpp" "$out/NativeAdrenoMemory.cpp"
cp "$driver/tests/test_submit.cpp" "$out/"
flags=(-g -O1 -w -I"$out" -I"$out/stub" -I"$driver" -I"$here/.." -I"$here")
for d in "$unixnu"/kits/*/; do flags+=(-I"$d"); done
pids=()
for f in "$here/$1.cpp" "$out"/NativeAdreno{Submit,Memory}.cpp "$here/../NativeAdrenoRing.cpp" "$driver"/NativeAdreno{Vm,SmmuMemory,Pool,PoolMemory,Preempt}.cpp \
         "$driver/tests/HostKernelHooks.cpp"; do
    [ -f "$f" ] || continue
    clang++ -std=c++20 "${flags[@]}" -include XnuMemoryFixture.h -c "$f" -o "$out/$(basename "$f").o" & pids+=($!)
done
for f in "$unixnu"/kits/ArmSmmu4K/*.c "$unixnu"/kits/*PM4*/*.c "$driver"/AdrenoPM4.c; do
    case $f in */test_*|*'*'*) continue ;; esac
    [ -f "$f" ] || continue
    clang "${flags[@]}" -c "$f" -o "$out/$(basename "$f").o" & pids+=($!)
done
bad=0; for p in "${pids[@]}"; do wait "$p" || bad=1; done
[ $bad = 0 ]
clang++ "$out"/*.o -o "$out/test"
"$out/test"
