// Shaders that never end, or only by discarding, and two that do: a Mac compiles all of them, so must we. Run by test.sh.
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; float2 t; };
kernel void always(device atomic_uint *out [[buffer(0)]]) { while (true) atomic_fetch_add_explicit(out, 1, memory_order_relaxed); }
kernel void alwaysWithValues(device uint *out [[buffer(0)]], texture2d<float, access::write> t [[texture(0)]], uint2 id [[thread_position_in_grid]])
{ uint n = out[id.x]; while (true) { n = n * 5 + out[n & 63]; out[id.y] = n; t.write(float4(n), id); if (n == 7) n += id.x; } }
kernel void sometimes(device uint *out [[buffer(0)]], uint id [[thread_position_in_grid]]) { if (out[id] == 3) while (true) out[id]++; out[id] = 9; }
kernel void bothNever(device uint *out [[buffer(0)]], uint id [[thread_position_in_grid]]) { if (out[id] == 3) { while (true) out[id]++; } else { while (true) out[id] += 2; } }
vertex V vs(uint i [[vertex_id]], constant float4 *p [[buffer(0)]]) { V v; v.p = p[i]; v.t = p[i].xy; while (p[0].x > 2) v.p.x += p[1].x; return v; }
fragment float4 onlyDiscards(V v [[stage_in]]) { while (true) { if (v.t.x > 0) discard_fragment(); } return float4(1); }
fragment float4 normal(V v [[stage_in]]) { if (v.t.x > 0.5) discard_fragment(); return float4(v.t, 0, 1); }
