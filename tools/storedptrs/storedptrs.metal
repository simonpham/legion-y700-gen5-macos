// Pointers that a shader keeps for later: see storedptrs.mm
#include <metal_stdlib>
using namespace metal;
struct Args { device uint *a; device uint *b; device uint *c; };
struct Pair { device uint *p; device uint *q; uint n; };

// Addresses from an argument buffer in a local array, read back in a loop
kernel void args_array(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    device uint *p[3] = { args.a, args.b, args.c };
    uint sum = 0;
    for (uint k = 0; k < 3; ++k) { if ((i + k) % 5u != 4u) sum = sum * 1000u + p[(i + k) % 3u][k]; }
    out[i] = sum;
}
// One place that gets one of two addresses
kernel void args_either(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    Pair s; s.n = i;
    if (i & 1u) { s.p = args.a; s.q = args.b; } else { s.p = args.b; s.q = args.c; }
    volatile thread Pair *v = &s;
    uint r = 0;
    for (uint k = 0; k < (i % 4u) + 1u; ++k) r += v->p[k] * 3u + v->q[k];
    out[i] = r;
}
// A struct with bound buffers, handed to a function several times
static uint __attribute__((noinline)) take(Pair s, uint i, uint k) {
    uint r = 0; device uint *w = s.p;
    for (uint j = 0; j <= k; ++j) { if ((i + j) & 1u) w = s.q; r = r * 7u + w[j]; }
    return r;
}
kernel void bound_struct(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    Pair s; s.p = bound; s.q = other; s.n = i;
    thread Pair *volatile hide = &s;
    uint r = take(*hide, i, i % 3u);
    if (r % 3u == 1u) { r += take(*hide, i + 1u, 2u); if (r % 5u == 2u) r ^= take(*hide, i, 1u); }
    out[i] = r;
}
// An address or a bound buffer
kernel void mixed(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    device uint *p = (i & 1u) ? args.a : bound;
    uint r = 0;
    for (uint k = 0; k < (i % 4u) + 1u; ++k) { r = r * 11u + p[k]; if (r & 1u) p = args.b; else if (r & 2u) p = bound; }
    out[i] = r;
}
// The same through an array of both kinds
kernel void mixed_array(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    device uint *p[4] = { args.a, bound, args.b, bound + 2 };
    uint r = 0;
    for (uint k = 0; k < (i % 4u) + 1u; ++k) r = r * 13u + p[(i + k * r) & 3u][k];
    out[i] = r;
}
// Both kinds, each some way into its buffer, that move on
kernel void distance(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    device uint *p;
    if (i & 1u) p = args.a + (i & 3u); else p = bound + 1;
    uint r = 0;
    for (uint k = 0; k < (i % 5u); ++k) { r = r * 3u + *p; p += 1; if ((r & 7u) == 5u) p = args.c + k; }
    out[i] = r + *p;
}
// A function goes through the caller's array
static uint __attribute__((noinline)) walk(thread device uint **list, device uint *start, uint n, uint i) {
    uint r = 0; device uint *p = start;
    for (uint k = 0; k < n; ++k) { r = r * 5u + p[k]; p = list[(r + i) % 3u]; }
    return r;
}
kernel void through_array(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    device uint *list[3] = { bound, other, args.b };
    out[i] = walk(list, other, i % 6u, i) + walk(list, args.a, 2u + (i & 1u), i + 1u);
}
// A whole struct copied, in one branch or the other
kernel void copied(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    Pair one = { bound, args.a, 1 }, two = { args.b, other, 2 }, now = one;
    uint r = 0;
    for (uint k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.p[k] + now.q[k] * now.n; if ((r >> 3) & 1u) now = two; else if ((r >> 4) & 1u) now = one; }
    out[i] = r;
}
// Textures the same way
struct Two { texture2d<uint> x, y; };
kernel void textures(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], texture2d<uint> t0 [[texture(0)]], texture2d<uint> t1 [[texture(1)]], uint i [[thread_position_in_grid]]) {
    Two one = { t0, t1 }, two = { t1, t0 }, now = one;
    uint r = 0;
    for (uint k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.x.read(uint2(k, 0)).x + now.y.read(uint2(k, 0)).x * 2u; if ((r >> 3) & 1u) now = two; else if ((r >> 4) & 1u) now = one; }
    out[i] = r;
}
struct One { device uint *p; };
// A struct with one pointer: its copies are copies of a 64-bit number
kernel void one_bound(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    One list[3] = { { bound }, { other }, { bound + 3 } };
    One now = list[i % 3u];
    uint r = 0;
    for (uint k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.p[k]; if ((r >> 3) & 1u) now = list[(i + k) % 3u]; }
    out[i] = r;
}
kernel void one_args(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    One list[3] = { { args.a }, { args.b }, { args.c } };
    One now = list[i % 3u];
    uint r = 0;
    for (uint k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.p[k]; if ((r >> 3) & 1u) now = list[(i + k) % 3u]; }
    out[i] = r;
}
// The number itself
kernel void as_number(constant Args &args [[buffer(0)]], device uint *out [[buffer(1)]], device uint *bound [[buffer(2)]], device uint *other [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    ulong now = (ulong)((i & 1u) ? bound : args.b);
    uint r = 0;
    for (uint k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + ((device uint *)now)[k]; if ((r >> 3) & 1u) now = (ulong)(other + 1); }
    out[i] = r;
}
