// The calls carry stand-in names: Apple's compiler refuses names with air. in a source. rename.py gives them the real ones in the finished library.
#include <metal_stdlib>
using namespace metal;
struct _event;
struct Way { ulong to_row, to_step; ulong2 to; ulong from_row, from_step; ulong2 from, origin; };
thread _event *copy(ulong size, ulong align, threadgroup void *, ulong, ulong, ulong2, const device void *, ulong, ulong, ulong2, ulong2, int mode) __asm("llvm.imdgroup_async_copy_2d.p3i8.p1i8");
thread _event *copy(ulong size, ulong align, device void *, ulong, ulong, ulong2, const threadgroup void *, ulong, ulong, ulong2, ulong2, int mode) __asm("llvm.imdgroup_async_copy_2d.p1i8.p3i8");
void wait_for(int n, thread _event **) __asm("llvm.ait_simdgroup_events");
#define ARGS const device uchar *a [[buffer(0)]], device uchar *o [[buffer(1)]], constant Way &w [[buffer(2)]], threadgroup uchar *t [[threadgroup(0)]], uint l [[thread_index_in_threadgroup]], uint n [[threads_per_threadgroup]], uint q [[simdgroup_index_in_threadgroup]], uint g [[threadgroup_position_in_grid]]
#define IN(T, M) kernel void in_##T##_##M(ARGS) { o += g * 16384; a += g * 1024; for (uint i = l; i < 16384; i += n) t[i] = 0xaa; threadgroup_barrier(mem_flags::mem_threadgroup); \
    if (q == 0) { thread _event *e = copy(sizeof(T), alignof(T), t, w.to_row, w.to_step, w.to, a, w.from_row, w.from_step, w.from, w.origin, M); wait_for(1, &e); } \
    threadgroup_barrier(mem_flags::mem_threadgroup); for (uint i = l; i < 16384; i += n) o[i] = t[i]; }
#define OUT(T, M) kernel void out_##T##_##M(ARGS) { o += g * 16384; a += g * 1024; for (uint i = l; i < 16384; i += n) t[i] = a[i]; threadgroup_barrier(mem_flags::mem_threadgroup); \
    if (q == 0) { thread _event *e[2]; e[0] = copy(sizeof(T), alignof(T), o, w.to_row, w.to_step, w.to, t, w.from_row, w.from_step, w.from, w.origin, M); \
        e[1] = copy(sizeof(T), alignof(T), o + 12288, 4, 1, ulong2(2, 2), t, w.from_row, w.from_step, w.from, ulong2(0), M); wait_for(2, e); } }
#define BOTH(T) IN(T, 0) IN(T, 1) OUT(T, 0) OUT(T, 1)
BOTH(uchar) BOTH(half) BOTH(float) BOTH(float2) BOTH(float4) IN(half3, 0) IN(packed_half3, 0)
