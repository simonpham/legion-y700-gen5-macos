#!/bin/bash
# modes.sh PROGRAM OUTDIR: every mode of a8xx_perf_rules_test with the settings its comments ask for
P=$1; O=$2; mkdir -p "$O"
run() { local m=$1; shift; env "$@" "$P" "$m" > "$O/$m.txt" 2> "$O/$m.err"; echo "$m $?" >> "$O/exit.tmp"; }
: > "$O/exit.tmp"
N=NATIVE_METAL
for m in layout ds-clear on vsc-on narrow-on perfctr-on dsres-on ubwc-mip-on lrzdir-off gmemlrz-on fewdraw-on compvsc-on learn-off hazard-on scoped-on cleanonly-on fastsub-on present-on profext-off passdraws-off ccuguard-on genclear-off binvs-off b2t dsmips ccukeep-on; do run $m A=1 & done
run comp-off ${N}_DISABLE_A840_COMPOSITOR_SYSMEM=1 & run lrz-off ${N}_DISABLE_LRZ=1 & run clear-off ${N}_DISABLE_A840_SYSMEM_CLEAR_AREA=1 & run clip-off ${N}_DISABLE_GMEM_SCISSOR_CLIP=1 &
run fsync-on ${N}_ENABLE_FAST_SYNC=1 & run fsync-refused ${N}_ENABLE_FAST_SYNC=1 ${N}_DISABLE_FAST_SYNC=1 & run fsync-off ${N}_DISABLE_FAST_SYNC=1 &
run off ${N}_DISABLE_A840_COMPOSITOR_SYSMEM=1 ${N}_DISABLE_LRZ=1 ${N}_DISABLE_A840_SYSMEM_CLEAR_AREA=1 ${N}_DISABLE_GMEM_SCISSOR_CLIP=1 ${N}_DISABLE_FAST_SYNC=1 ${N}_A840_SYSMEM_FIRST=0 ${N}_A840_SMALL_PASS_PIXELS=0 &
run fbd-off ${N}_FB_FETCH_DRAIN=0 & run fbd-all ${N}_FB_FETCH_DRAIN=2 & run fbd-spm ${N}_FB_FETCH_SPM=1 & run first-off ${N}_A840_SYSMEM_FIRST=0 & run first-2 ${N}_A840_SYSMEM_FIRST=2 &
run vsc-off NM_A840_VSC=0 & run narrow-off NM_A840_VSC=0 & run lrzdir-on NM_A840_LRZ_DIR=1 & run perfctr-off NM_A840_PERFCTR=0 & run dsres-off NM_A840_DSRESOLVE=0 & run ubwc-mip-off NM_A840_UBWC_MIP=0 &
run gmemlrz-off NM_A840_GMEM_LRZ=0 & run fewdraw-off ${N}_DISABLE_A840_FEWDRAW_DEMOTE=1 & run compvsc-off NM_A840_COMPOSITOR_VSC=0 & run learn-on NM_A840_AUTOTUNE_LEARN=1 & run hazard-off ${N}_DISABLE_HAZARD_SP_FAST_SYNC=1 &
run scoped-off ${N}_DISABLE_SCOPED_FENCE_SYNC=1 & run cleanonly-off ${N}_DISABLE_CACHE_CLEAN_ONLY=1 & run fastsub-off ${N}_DISABLE_FAST_SUBMIT_END=1 & run present-off ${N}_DISABLE_PRESENT_SHORT=1 &
run profext-on ${N}_PROFILE_PASSES_EXT=1 & run passdraws-on ${N}_PROFILE_PASS_DRAWS=1 & run ccuguard-off ${N}_DISABLE_CCU_GUARD=1 & run genclear-on ${N}_GENERIC_CLEAR=1 & run binvs-on ${N}_BINVS_STRIP=1 &
run prof-on A=1 & run prof-off A=1 & run bsafe-on A=1 & run bsafe-off ${N}_DISABLE_BINDLESS_SAFE=1 & run unmrt-on ${N}_UNBOUND_MRT=1 & run unmrt-off A=1 & run ccukeep-off ${N}_DISABLE_CCU_GUARD=1 &
wait; sort "$O/exit.tmp" > "$O/exit.txt"; rm "$O/exit.tmp"
