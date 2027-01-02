// tools/speedmap: where is our graphics driver slow for no good reason? Some hundred small workloads, each for itself: arithmetic, memory, atomics, threadgroup
// memory, textures, drawing, copies. The two chips are not equally fast, so a single number says little; but the ratio should be about the same everywhere,
// and what stands out is worth a look. A wide blur took a hundred times as long as on an M1 Pro (BACKLOG 215), and nobody had noticed.
//   speedmap OUT [NAMEPART]         runs, one line a case: NAME, ms for the work, ms to compile it, the job's error if it had one
//   speedmap source NAMEPART        the shaders, for the shader farm
//   speedmap compare A B [TIMES]    B against A: ratio of every case, sorted; those TIMES (default 3) above the middle ratio are marked
// Every case is repeated within a job until that takes 10 ms, so that the chip's clock is up; the least of seven jobs counts, by the chip's own times.
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o speedmap speedmap.mm && codesign -s - -f speedmap
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <functional>
#include <map>
#include <string>
#include <vector>

static id<MTLDevice> dev; static id<MTLCommandQueue> queue;
static const uint32_t W = 1024;
static id<MTLBuffer> A, B, C, D, Args; static id<MTLTexture> t8, tf, tr, t3, tc, ta, td, big, o8, of, orw, small, inBytes; static std::vector<id<MTLTexture>> many;

struct Compute { const char *name, *body, *before; };     // a million threads each; body: r is a float4, i the thread, g its place
#define K(name, body) {name, body, ""}
static const Compute kernels[] = {
    // arithmetic, 128 rounds a thread
    K("mad float4", "float4 x = p; L(128) x = x * 0.999f + 0.5f; r = x;"),
    K("mad half4", "half4 x = half4(p); L(128) x = x * 0.99h + 0.5h; r = float4(x);"),
    K("mad float", "float x = p.x; L(256) x = x * 0.999f + 0.5f; r = x;"),
    K("divide", "float x = p.x + 2; L(64) x = 7.0f / x + p.y; r = x;"),
    K("square root", "float x = p.x + 2; L(64) x = sqrt(x) + p.y; r = x;"),
    K("normalize", "float3 x = p.xyz + 1; L(64) x = normalize(x + p.y); r.xyz = x;"),
    K("sine", "float x = p.x; L(64) x = sin(x) + p.y; r = x;"),
    K("exp and log", "float x = p.x + 1; L(32) x = log2(exp2(x) + p.y); r = x;"),
    K("power", "float x = p.x + 1; L(32) x = pow(x, p.y + 0.5f) + 1; r = x;"),
    K("atan2", "float x = p.x + 1; L(32) x = atan2(x, p.y + 0.5f) + 1; r = x;"),
    K("floor, fract, step", "float4 x = p; L(64) x = fract(x * 3.1f) + floor(p * 5) * step(x, 0.5f); r = x;"),
    K("min, max, clamp", "float4 x = p; L(128) x = clamp(max(x, p.yzwx) * 1.1f, 0.1f, min(p.wzyx, x) + 1); r = x;"),
    K("integer add, xor, shift", "uint x = i; L(128) x = (x ^ (x << 5)) + 0x9e3779b9u + (x >> 7); r = float(x);"),
    K("integer multiply", "uint x = i; L(128) x = x * 1664525u + 1013904223u; r = float(x);"),
    K("integer divide", "uint x = i + 7; L(32) x = 0xfffffffu / (x | 1) + i; r = float(x);"),
    K("integer remainder, signed", "int x = int(i) + 7; L(32) x = (0x7ffffff % (x | 1)) + int(i); r = float(x);"),
    K("16-bit integers", "ushort4 x = ushort4(i); L(128) x = x * ushort(171) + ushort(11213); r = float4(x);"),
    K("64-bit add, shift", "ulong x = i; L(64) x = (x << 13 ^ x) + 0x9e3779b97f4a7c15ul; r = float(uint(x >> 32));"),
    K("64-bit multiply", "ulong x = i; L(32) x = x * 6364136223846793005ul + 1442695040888963407ul; r = float(uint(x >> 32));"),
    K("multiply, high half", "uint x = i | 1; L(64) x = mulhi(x, 0xd2511f53u) ^ i; r = float(x);"),
    K("popcount, clz, reverse", "uint x = i; L(64) x = popcount(x) + clz(x ^ i) + reverse_bits(x + 3); r = float(x);"),
    K("extract, insert bits", "uint x = i; L(64) x = insert_bits(x, extract_bits(x, i & 15, 7), (i >> 4) & 15, 9) + 1; r = float(x);"),
    K("matrix by vector", "float4x4 m = float4x4(p, p.yzwx, p.zwxy, p.wxyz); float4 x = p; L(32) x = m * x * 0.4f; r = x;"),
    K("matrix by matrix", "float4x4 m = float4x4(p, p.yzwx, p.zwxy, p.wxyz), x = m; L(16) x = m * x * 0.4f; r = x[0] + x[3];"),
    K("pack and unpack", "float4 x = p; L(32) x = unpack_unorm4x8_to_float(pack_float_to_unorm4x8(x)) * 0.9f + 0.05f; r = x;"),
    K("half to float and back", "float4 x = p; L(64) x = float4(half4(x * 1.01f)) + p; r = x;"),
    K("isfinite, select", "float4 x = p; L(64) x = select(x * 1.5f, p, isinf(x) || isnan(x)) + 0.1f; r = x;"),
    K("fma, precise", "float x = p.x; L(128) x = fma(x, 0.99f, p.y); r = x;"),
    // branches
    K("mandelbrot", "float2 q = (float2(g) / 512 - 1.4f), z = 0; uint n = 0; while (n < 256 && dot(z, z) < 4) z = float2(z.x * z.x - z.y * z.y, 2 * z.x * z.y) + q, ++n; r = n;"),
    K("loop of uneven length", "uint n = c[i & 0xffff] & 127; float x = 0; for (uint k = 0; k < n; ++k) x = x * 0.9f + float(k); r = x;"),
    K("if, both sides", "float x = p.x; L(64) { if ((i >> (n & 7)) & 1) x = sin(x); else x = x * 0.5f + 1; } r = x;"),
    K("switch of 16", "uint x = i; L(32) { switch (x & 15) { case 0: x += 3; break; case 1: x ^= 77; break; case 2: x *= 5; break; case 3: x -= 9; break; case 4: x = x << 1 | 1; break; case 5: x = x >> 1; break; case 6: x += i; break; case 7: x ^= i; break; "
      "case 8: x *= 7; break; case 9: x = ~x; break; case 10: x += n; break; case 11: x ^= n; break; case 12: x = popcount(x); break; case 13: x = clz(x) + i; break; case 14: x *= x; break; default: x += 1; } } r = float(x);"),
    K("ray march of spheres", "float3 from = float3(float2(g) / 512 - 1, -3), d = normalize(float3(float2(g) / 1024 - 0.5f, 1)); float t = 0; for (int k = 0; k < 64; ++k) { float3 q = fract(from + d * t) - 0.5f; float s = length(q) - 0.2f; if (s < 0.001f) break; t += s; } r = t;"),
    {"function not inlined", "float x = p.x; L(32) x = far_away(x, p.y); r = x;", "__attribute__((noinline)) static float far_away(float a, float b) { return sin(a) * b + sqrt(abs(a)) + 1; }"},
    // arrays of a thread's own, tables
    K("own array of 16", "float x[16]; for (uint k = 0; k < 16; ++k) x[k] = p.x + k; L(64) x[(i + n) & 15] = x[(i * 7 + n) & 15] + 1; r = x[i & 15];"),
    K("own array of 64", "float x[64]; for (uint k = 0; k < 64; ++k) x[k] = p.x + k; L(64) x[(i + n) & 63] = x[(i * 7 + n) & 63] + 1; r = x[i & 63];"),
    K("own array of 256", "float x[256]; for (uint k = 0; k < 256; ++k) x[k] = p.x + k; L(64) x[(i + n) & 255] = x[(i * 7 + n) & 255] + 1; r = x[i & 255];"),
    {"table of 64 constants", "float x = 0; L(64) x += table[(i + n * 5) & 63]; r = x;", "constant float table[64] = {1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1,2,3,4,5,6,7,8,9,1};"},
    {"table of 16 constants", "float x = 0; L(64) x += table[(i + n * 5) & 15]; r = x;", "constant float table[16] = {0.5,7.5,14.5,21.5,5.5,12.5,19.5,3.5,10.5,17.5,1.5,8.5,15.5,22.5,6.5,13.5};"},
    {"table of 64, one place for all", "float x = 0; uint many = uint(k4[1].x) + 64; L(many) x += table[(n * 5) & 63] * x + p.x; r = x;", "constant float table[64] = {0.5,7.5,14.5,21.5,5.5,12.5,19.5,3.5,10.5,17.5,1.5,8.5,15.5,22.5,6.5,13.5,20.5,4.5,11.5,18.5,2.5,9.5,16.5,0.5,7.5,14.5,21.5,5.5,12.5,19.5,3.5,10.5,17.5,1.5,8.5,15.5,22.5,6.5,13.5,20.5,4.5,11.5,18.5,2.5,9.5,16.5,0.5,7.5,14.5,21.5,5.5,12.5,19.5,3.5,10.5,17.5,1.5,8.5,15.5,22.5,6.5,13.5,20.5,4.5};"},
    {"table of 16 float4", "float4 x = 0; L(64) x += table[(i + n * 5) & 15]; r = x;", "constant float4 table[16] = {{0,0.5,0,0.25},{1,3.5,5,1.25},{2,6.5,10,4.25},{3,2.5,4,9.25},{4,5.5,9,3.25},{5,1.5,3,12.25},{6,4.5,8,10.25},{7,0.5,2,10.25},{8,3.5,7,12.25},{9,6.5,1,3.25},{10,2.5,6,9.25},{11,5.5,0,4.25},{12,1.5,5,1.25},{13,4.5,10,0.25},{14,0.5,4,1.25},{15,3.5,9,4.25}};"},
    {"table of 32 float4, one place for all", "float4 x = 0; uint many = uint(k4[1].x) + 64; L(many) x += table[(n * 5) & 31] * x + p; r = x;", "constant float4 table[32] = {{0,0.5,0,0.25},{1,3.5,5,1.25},{2,6.5,10,4.25},{3,2.5,4,9.25},{4,5.5,9,3.25},{5,1.5,3,12.25},{6,4.5,8,10.25},{7,0.5,2,10.25},{8,3.5,7,12.25},{9,6.5,1,3.25},{10,2.5,6,9.25},{11,5.5,0,4.25},{12,1.5,5,1.25},{13,4.5,10,0.25},{14,0.5,4,1.25},{15,3.5,9,4.25},{16,6.5,3,9.25},{17,2.5,8,3.25},{18,5.5,2,12.25},{19,1.5,7,10.25},{20,4.5,1,10.25},{21,0.5,6,12.25},{22,3.5,0,3.25},{23,6.5,5,9.25},{24,2.5,10,4.25},{25,5.5,4,1.25},{26,1.5,9,0.25},{27,4.5,3,1.25},{28,0.5,8,4.25},{29,3.5,2,9.25},{30,6.5,7,3.25},{31,2.5,1,12.25}};"},
    {"table of 12 float2, a few reads", "float2 x = 0; L(4) x += table[(i + n) % 12] * p.xy; r.xy = x;", "constant float2 table[12] = {{0.5,0.25},{1.5,5.25},{2.5,3.25},{3.5,1.25},{4.5,6.25},{5.5,4.25},{6.5,2.25},{7.5,0.25},{8.5,5.25},{9.5,3.25},{10.5,1.25},{11.5,6.25}};"},
    K("own array, filled in order", "float4 x[32]; for (uint k = 0; k < 32; ++k) x[k] = p * k; float4 s = 0; for (uint k = 0; k < 32; ++k) s += x[31 - k] * x[k]; r = s;"),
    // buffers
    K("read floats in order", "float x = 0; L(32) x += a[(i * 32 + n) & M]; r = x;"),
    K("read float4 in order", "float4 x = 0; L(16) x += ((device float4 *)a)[(i * 16 + n) & (M >> 2)]; r = x;"),
    K("read bytes in order", "uint x = 0; L(32) x += ((device uchar *)a)[(i * 32 + n) & (M * 4 + 3)]; r = float(x);"),
    K("read shorts in order", "uint x = 0; L(32) x += ((device ushort *)a)[(i * 32 + n) & (M * 2 + 1)]; r = float(x);"),
    K("read packed_float3", "float3 x = 0; L(16) x += float3(((device packed_float3 *)a)[(i * 16 + n) & (M >> 2)]); r.xyz = x;"),
    K("read halves in order", "half4 x = 0; L(16) x += ((device half4 *)a)[(i * 16 + n) & (M >> 1)]; r = float4(x);"),
    K("read a small range", "float x = 0; L(64) x += a[(i + n * 7) & 1023]; r = x;"),
    K("read here and there, 64 KB", "uint x = i; L(16) x = c[(x * 1664525u + 77) & 0x3fff]; r = float(x);"),
    K("read here and there, 16 MB", "uint x = i; L(8) x = c[(x * 1664525u + 77) & M]; r = float(x);"),
    K("read constants", "float4 x = 0; L(32) x += k4[(i + n) & 15]; r = x;"),
    K("write floats", "for (uint n = 0; n < 8; ++n) b[(i * 8 + n) & M] = i + n;"),
    K("write float4", "for (uint n = 0; n < 4; ++n) ((device float4 *)b)[(i * 4 + n) & (M >> 2)] = p + n;"),
    K("write halves", "for (uint n = 0; n < 8; ++n) ((device half *)b)[(i * 8 + n) & (M * 2 + 1)] = half(n);"),
    K("write shorts", "for (uint n = 0; n < 8; ++n) ((device ushort *)b)[(i * 8 + n) & (M * 2 + 1)] = ushort(i + n);"),
    K("write bytes", "for (uint n = 0; n < 8; ++n) ((device uchar *)b)[(i * 8 + n) & (M * 4 + 3)] = uchar(i + n);"),
    // the chip's two own ways to write one byte, BACKLOG 191: by an address, and by a description of the memory in bytes
    K("write bytes, by address", "for (uint n = 0; n < 8; ++n) reach.bytes[(i * 8 + n) & (M * 4 + 3)] = uchar(i + n);"),
    K("write bytes, texture buffer", "for (uint n = 0; n < 8; ++n) bytes.write(uint4((i + n) & 255), (i * 8 + n) & (M * 4 + 3));"),
    K("write shorts, by address", "for (uint n = 0; n < 8; ++n) ((device ushort *)reach.bytes)[(i * 8 + n) & (M * 2 + 1)] = ushort(i + n);"),
    K("write bytes here and there", "for (uint n = 0; n < 8; ++n) ((device uchar *)b)[((i * 8 + n) * 40503u) & (M * 4 + 3)] = uchar(i + n);"),
    K("write bytes here and there, by address", "for (uint n = 0; n < 8; ++n) reach.bytes[((i * 8 + n) * 40503u) & (M * 4 + 3)] = uchar(i + n);"),
    K("write bytes here and there, texture buffer", "for (uint n = 0; n < 8; ++n) bytes.write(uint4((i + n) & 255), ((i * 8 + n) * 40503u) & (M * 4 + 3));"),
    K("write uchar4", "for (uint n = 0; n < 8; ++n) ((device uchar4 *)b)[(i * 8 + n) & M] = uchar4(i + n);"),
    K("write packed_float3", "for (uint n = 0; n < 4; ++n) ((device packed_float3 *)b)[(i * 4 + n) & (M >> 2)] = packed_float3(p.xyz);"),
    K("read, change, write", "for (uint n = 0; n < 8; ++n) b[(i * 8 + n) & M] += 1;"),
    K("copy with float4", "for (uint n = 0; n < 4; ++n) ((device float4 *)b)[(i * 4 + n) & (M >> 2)] = ((device float4 *)a)[(i * 4 + n) & (M >> 2)];"),
    // atomics
    K("atomic add, one counter", "atomic_fetch_add_explicit((device atomic_uint *)b, 1, memory_order_relaxed);"),
    K("atomic add, one counter, own number", "atomic_fetch_add_explicit((device atomic_uint *)b, i & 7, memory_order_relaxed);"),
    K("a place in a list by a counter", "if (i % 3) r = float(atomic_fetch_add_explicit((device atomic_uint *)b, 1, memory_order_relaxed) & 1023);"),
    // few threads: without a sum per thread group a million of them take seconds, and a job that long has stopped the tablet (BACKLOG 172)
    K("atomic add of floats, one place, 4096 threads", "if (i < 4096) atomic_fetch_add_explicit((device atomic_float *)b, 1.0f, memory_order_relaxed);"),
    K("atomic max, one place", "atomic_fetch_max_explicit((device atomic_uint *)b, i, memory_order_relaxed);"),
    K("atomic add, 256 counters", "atomic_fetch_add_explicit((device atomic_uint *)b + (c[i & M] & 255), 1, memory_order_relaxed);"),
    K("atomic add, a counter each", "atomic_fetch_add_explicit((device atomic_uint *)b + (i & M), 1, memory_order_relaxed);"),
    K("atomic max, 64K numbers", "atomic_fetch_max_explicit((device atomic_uint *)b + (c[i & M] & 0xffff), i, memory_order_relaxed);"),
    K("atomic compare and swap", "device atomic_uint *q = (device atomic_uint *)b + (i & M); uint e = 0; atomic_compare_exchange_weak_explicit(q, &e, i, memory_order_relaxed, memory_order_relaxed); r = float(e);"),
    K("atomic add of floats", "atomic_fetch_add_explicit((device atomic_float *)b + (i & 0xffff), 1.0f, memory_order_relaxed);"),
    // within a group of 64
    K("group memory, own cell", "threadgroup float s[256]; for (uint n = 0; n < 32; ++n) s[l * 4 + (n & 3)] = n + p.x; barrier(); r = s[(l * 4 + 5) & 255];"),
    K("group memory, neighbours", "threadgroup float s[64]; s[l] = p.x; barrier(); float x = 0; L(64) x += s[(l + n * 5) & 63]; r = x;"),
    K("group memory, half4", "threadgroup half4 s[64]; s[l] = half4(p); barrier(); half4 x = 0; L(64) x += s[(l + n * 5) & 63]; r = float4(x);"),
    K("group memory, bytes", "threadgroup uchar s[256]; for (uint n = 0; n < 4; ++n) s[l * 4 + n] = uchar(l + n); barrier(); uint x = 0; L(32) x += s[(l + n * 5) & 255]; r = float(x);"),
    K("group atomics", "threadgroup atomic_uint s[16]; if (l < 16) atomic_store_explicit(&s[l], 0, memory_order_relaxed); barrier(); L(16) atomic_fetch_add_explicit(&s[(l + n) & 15], n, memory_order_relaxed); barrier(); r = float(atomic_load_explicit(&s[l & 15], memory_order_relaxed));"),
    K("barriers", "threadgroup float s[64]; s[l] = p.x; L(16) { barrier(); float x = s[(l + 1) & 63]; barrier(); s[l] = x + 1; } r = s[l];"),
    K("sort of 64 in a group", "threadgroup float s[64]; s[l] = a[i & M]; for (uint k = 2; k <= 64; k <<= 1) for (uint j = k >> 1; j; j >>= 1) { barrier(); uint q = l ^ j; bool up = (l & k) == 0; float x = s[l], y = s[q]; barrier(); s[l] = ((l < q) == up) ? min(x, y) : max(x, y); } barrier(); r = s[l];"),
    K("prefix sum in a group", "threadgroup uint s[64]; s[l] = i; for (uint j = 1; j < 64; j <<= 1) { barrier(); uint x = l >= j ? s[l - j] : 0; barrier(); s[l] += x; } barrier(); r = float(s[l]);"),
    K("simd_sum", "float x = p.x; L(32) x = simd_sum(x) * 0.01f; r = x;"),
    K("simd_prefix_sum", "float x = p.x; L(16) x = simd_prefix_exclusive_sum(x) * 0.01f + p.y; r = x;"),
    K("simd_broadcast_first, any", "float x = p.x; L(32) x = simd_broadcast_first(x) + (simd_any(x > n) ? 1 : 0); r = x;"),
    K("simd_shuffle, own index", "float x = p.x; L(8) x = simd_shuffle(x, ushort((sl * 7 + n) & 15)) + 1; r = x;"),
    K("simd_shuffle_down", "float x = p.x; L(32) x = simd_shuffle_down(x, 1) + 1; r = x;"),
    K("quad_sum", "float x = p.x; L(32) x = quad_sum(x) * 0.2f; r = x;"),
    K("simd matrix product", "simdgroup_float8x8 x, y; simdgroup_load(x, a + (i & 0xffff0), 8); simdgroup_load(y, a + 64, 8); L(8) x = x * y; simdgroup_store(x, b + (i & 0xffff0), 8);"),
    // textures
    K("read a texture", "L(16) r += t8.read((g + n) & 1023);"),
    K("read, 16-bit floats", "L(16) r += tf.read((g + n) & 1023);"),
    K("read, one 32-bit float", "L(16) r += tr.read((g + n) & 1023);"),
    K("sample, nearest", "constexpr sampler s(filter::nearest, address::repeat); L(16) r += t8.sample(s, (float2(g) + n) / 1024, level(0));"),
    K("sample, linear", "constexpr sampler s(filter::linear, address::repeat); L(16) r += t8.sample(s, (float2(g) + n + 0.3f) / 1024, level(0));"),
    K("sample, linear, 16-bit floats", "constexpr sampler s(filter::linear, address::repeat); L(16) r += tf.sample(s, (float2(g) + n + 0.3f) / 1024, level(0));"),
    K("sample, between levels", "constexpr sampler s(filter::linear, mip_filter::linear, address::repeat); L(16) r += t8.sample(s, (float2(g) + n + 0.3f) / 1024, level(1.5f));"),
    K("sample, own gradients", "constexpr sampler s(filter::linear, mip_filter::linear, address::repeat); L(8) r += t8.sample(s, (float2(g) + n) / 1024, gradient2d(float2(p.x, 0) * 0.01f, float2(0, p.y) * 0.01f));"),
    K("sample, anisotropic", "constexpr sampler s(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(16)); L(4) r += t8.sample(s, (float2(g) + n) / 1024, gradient2d(float2(0.016f, 0), float2(0, 0.001f)));"),
    K("sample here and there", "constexpr sampler s(filter::linear, address::repeat); float2 q = p.xy; L(8) { float4 v = big.sample(s, q, level(0)); r += v; q = fract(q * 7.7f + v.xy + 0.37f); }"),
    K("gather", "constexpr sampler s(filter::linear, address::repeat); L(8) r += t8.gather(s, (float2(g) + n) / 1024);"),
    K("sample 3D", "constexpr sampler s(filter::linear, address::repeat); L(8) r += t3.sample(s, float3(float2(g) / 64, n / 8.0f) + 0.01f, level(0));"),
    K("sample a cube", "constexpr sampler s(filter::linear); L(8) r += tc.sample(s, p.xyz - 0.5f + n * 0.01f, level(0));"),
    K("sample an array", "constexpr sampler s(filter::linear, address::repeat); L(8) r += ta.sample(s, (float2(g) + n + 0.3f) / 256, (i + n) & 7, level(0));"),
    K("shadow, 16 comparisons", "constexpr sampler s(filter::linear, compare_func::less, address::clamp_to_edge); L(16) r += td.sample_compare(s, (float2(g) + float2(n & 3, n >> 2) * 1.5f) / 1024, 0.5f, level(0));"),
    K("one of 64 textures, same", "L(8) r += m[(n * 9) & 63].read((g + n) & 63);"),
    K("one of 64 textures, 2 in a group", "L(4) r += m[((l >> 5) * 7 + n) & 63].read((g + n) & 63);"),
    K("one of 64 textures, 4 in a group", "L(4) r += m[((l >> 4) * 7 + n) & 63].read((g + n) & 63);"),
    K("one of 64 textures, 16 in a group", "L(4) r += m[((l >> 2) * 7 + n) & 63].read((g + n) & 63);"),
    K("one of 64 textures, each its own", "L(4) r += m[(i * 7 + n) & 63].read((g + n) & 63);"),
    K("write a texture", "o8.write(p, g);"),
    K("write, 16-bit floats", "of.write(p, g);"),
    K("read and write one texture", "orw.write(orw.read(g) + 1, g);"),
    K("blur of 65", "constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge); for (int n = -32; n <= 32; ++n) r += t8.sample(s, float2(g) + float2(n + 0.25f, 0.5f)) * k4[n & 15];"),
    K("blur of 9 x 9", "for (int y = -4; y <= 4; ++y) for (int x = -4; x <= 4; ++x) r += t8.read(uint2(clamp(int2(g) + int2(x, y), 0, 1023))) * 0.0123f;"),
    K("bilateral 7 x 7", "float4 m = t8.read(g); float w = 0; for (int y = -3; y <= 3; ++y) for (int x = -3; x <= 3; ++x) { float4 v = t8.read(uint2(clamp(int2(g) + int2(x, y), 0, 1023))); float4 d = v - m; float e = exp(-dot(d, d) * 8 - float(x * x + y * y) * 0.1f); r += v * e; w += e; } r /= w;"),
    K("median of 9", "float v[9]; int z = 0; for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) v[z++] = t8.read(uint2(clamp(int2(g) + int2(x, y), 0, 1023))).x; for (int j = 0; j < 5; ++j) for (int k = j + 1; k < 9; ++k) if (v[k] < v[j]) { float y = v[j]; v[j] = v[k]; v[k] = y; } r = v[4];"),
};
static std::string source(const Compute &k)
{
    std::string s = "#include <metal_stdlib>\n#include <metal_simdgroup_matrix>\nusing namespace metal;\n#define L(N) for (uint n = 0; n < N; ++n)\n#define barrier() threadgroup_barrier(mem_flags::mem_threadgroup)\nconstant uint M = 4 * 1024 * 1024 - 1;\nstruct Reach { device uchar *bytes; };\n";
    s += k.before;
    std::string b = k.body;
    auto has = [&](const char *w) { return b.find(w) != std::string::npos; };
    s += "\nkernel void k(device float *a [[buffer(0)]], device float *b [[buffer(1)]], device uint *c [[buffer(2)]], device float4 *o [[buffer(3)]], constant float4 *k4 [[buffer(4)]], texture2d<float> t8 [[texture(0)]], texture2d<float> tf [[texture(1)]], "
         "texture2d<float> tr [[texture(2)]], texture3d<float> t3 [[texture(3)]], texturecube<float> tc [[texture(4)]], texture2d_array<float> ta [[texture(5)]], depth2d<float> td [[texture(6)]], texture2d<float> big [[texture(7)]], ";
    if (has("o8.")) s += "texture2d<float, access::write> o8 [[texture(8)]], ";
    if (has("of.w")) s += "texture2d<float, access::write> of [[texture(9)]], ";
    if (has("orw.")) s += "texture2d<float, access::read_write> orw [[texture(10)]], ";
    if (has("reach.")) s += "constant Reach &reach [[buffer(5)]], ";
    if (has("bytes.w")) s += "texture_buffer<uint, access::write> bytes [[texture(11)]], ";
    if (has("m[")) s += "array<texture2d<float>, 64> m [[texture(16)]], ";
    s += "uint2 g [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint sl [[thread_index_in_simdgroup]]) {\n uint i = g.y * 1024 + g.x; float4 p = float4(g.x & 255, g.y & 255, (i >> 3) & 255, 77) / 255.0f, r = 0;\n " + b +
         "\n if (any(r != 0.123f)) o[i & 0xffff] = r;\n}\n";
    return s;
}

static id<MTLTexture> texture(MTLPixelFormat f, MTLTextureType type, uint32_t w, uint32_t h, uint32_t depth, uint32_t layers, uint32_t levels, MTLTextureUsage use, uint32_t samples = 1)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.pixelFormat = f, d.textureType = type, d.width = w, d.height = h, d.depth = depth, d.arrayLength = layers, d.mipmapLevelCount = levels, d.usage = use, d.sampleCount = samples;
    d.storageMode = MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:d];
}
static double run(const std::function<void(id<MTLCommandBuffer>, int)> &work, NSString **wrong)       // ms for the work once
{
    int times = 1; double best = 1e9;
    for (int n = -12, good = 0; n < 7 && good < 7; ++n) @autoreleasepool {
        id<MTLCommandBuffer> cb = [queue commandBuffer]; work(cb, times); [cb commit]; [cb waitUntilCompleted];
        if (cb.error) { *wrong = cb.error.localizedDescription; return 0; }
        const double ms = (cb.GPUEndTime - cb.GPUStartTime) * 1e3;
        if (ms < 10 && n < -3 && times < 4096) { times = std::min(4096, std::max(times + 1, int(times * std::min(16.0, 12 / std::max(ms, 0.001))))); continue; }
        if (n < -3) n = -3;                                                          // three to let the clock settle
        if (n >= 0) best = std::min(best, ms / times), ++good;
    }
    return best;
}

struct Drawn { const char *name, *vertex, *fragment; int kind; };                       // the drawing cases: see draw()
static const char *kHead = "#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 at [[position]]; float2 uv; float4 c; };\nstruct Wide { float4 at [[position]]; float4 v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, va, vb; };\n"
    "struct F4 { float4 a [[color(0)]], b [[color(1)]], c [[color(2)]], d [[color(3)]]; };\nstruct FD { float4 c [[color(0)]]; float z [[depth(any)]]; };\n"
    "static float2 corner(uint v) { return float2(v == 1 ? 3 : -1, v == 2 ? 3 : -1); }\n";
#define FULL "vertex V v(uint i [[vertex_id]], uint n [[instance_id]]) { V o; o.at = float4(corner(i), 0.5f, 1); o.uv = corner(i) * 0.5f + 0.5f; o.c = float4(o.uv, n & 1, 0.5f); return o; }"
#define NEAR "vertex V v(uint i [[vertex_id]], uint n [[instance_id]]) { V o; o.at = float4(corner(i), n / 64.0f, 1); o.uv = corner(i) * 0.5f + 0.5f; o.c = float4(o.uv, n & 1, 0.5f); return o; }"
#define FAR "vertex V v(uint i [[vertex_id]], uint n [[instance_id]]) { V o; o.at = float4(corner(i), 1 - n / 64.0f, 1); o.uv = corner(i) * 0.5f + 0.5f; o.c = float4(o.uv, n & 1, 0.5f); return o; }"
#define MANY "vertex V v(uint i [[vertex_id]]) { uint t = i / 3, k = i % 3; V o; float2 q = float2(t & 511, t >> 9) / 256 - 1; o.at = float4(q + float2(k == 1, k == 2) * 0.004f, 0.5f, 1); o.uv = q; o.c = float4(q, 1, 1); return o; }"
#define DOTS "struct P { float4 at [[position]]; float s [[point_size]]; }; vertex P v(uint i [[vertex_id]]) { P o; o.at = float4(float2(i & 255, i >> 8) / 128 - 1, 0.5f, 1); o.s = 8; return o; }"
#define FETCH "vertex V v(uint i [[vertex_id]], const device packed_float3 *a [[buffer(0)]], const device float4 *b [[buffer(1)]]) { uint t = i / 3, k = i % 3; V o; float2 q = float2(t & 511, t >> 9) / 256 - 1; o.at = float4(q + float2(k == 1, k == 2) * 0.004f + float3(a[i]).xy * 1e-9f, 0.5f, 1); o.uv = float3(a[i]).xy; o.c = b[i] + b[i + 7]; return o; }"
#define WIDE "vertex Wide v(uint i [[vertex_id]]) { Wide o; float4 p = float4(corner(i), 0.5f, 1); o.at = p; o.v0 = p; o.v1 = p * 2; o.v2 = p * 3; o.v3 = p * 4; o.v4 = p * 5; o.v5 = p * 6; o.v6 = p * 7; o.v7 = p * 8; o.v8 = p * 9; o.v9 = p + 1; o.va = p + 2; o.vb = p + 3; return o; }"
#define FLAT "fragment float4 f(V i [[stage_in]]) { return i.c; }"
#define HEAVY "fragment float4 f(V i [[stage_in]]) { float4 x = i.c; for (int n = 0; n < 32; ++n) x = sin(x) + 0.5f; return x; }"
enum { Plain, Hidden, Eight, Sixteen, Four, Blend, Depth, Msaa, MsaaDepth, Points, Lines, Triangles, Fetch, Indexed, Tiny, Passes, States, Indirect, DepthOnly, Stencil, Scissor };
static const Drawn drawn[] = {
    {"fill, 8 bits, seven of eight hidden", FULL, FLAT, Hidden}, {"fill, 8 bits", FULL, FLAT, Eight}, {"fill, 16-bit floats", FULL, FLAT, Sixteen}, {"fill, four targets", FULL, "fragment F4 f(V i [[stage_in]]) { return {i.c, i.c * 2, i.c * 3, i.c * 4}; }", Four},
    {"blend, 8 bits", FULL, FLAT, Blend}, {"fill with work", FULL, HEAVY, Eight},
    {"texture on the screen", FULL, "fragment float4 f(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::linear, mip_filter::linear); return t.sample(s, i.uv); }", Eight},
    {"texture, anisotropic", FULL, "fragment float4 f(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(16)); return t.sample(s, i.uv * float2(16, 1)); }", Eight},
    {"discard", FULL, "fragment float4 f(V i [[stage_in]]) { if (fract(i.uv.x * 512) < 0.5f) discard_fragment(); return i.c; }", Eight},
    {"reads what is there", FULL, "fragment float4 f(V i [[stage_in]], float4 was [[color(0)]]) { return was * 0.5f + i.c * 0.5f; }", Eight},
    {"twelve values to the pixel", WIDE, "fragment float4 f(Wide i [[stage_in]]) { return i.v0 + i.v1 * i.v2 + i.v3 + i.v4 * i.v5 + i.v6 + i.v7 * i.v8 + i.v9 + i.va * i.vb; }", Eight},
    {"derivatives", FULL, "fragment float4 f(V i [[stage_in]]) { float4 x = i.c; for (int n = 0; n < 16; ++n) x = fwidth(x * 3) + i.c; return x; }", Eight},
    {"64 deep, near first, work", NEAR, HEAVY, Depth}, {"64 deep, far first", FAR, FLAT, Depth}, {"64 deep, near first, discard", NEAR, "fragment float4 f(V i [[stage_in]]) { float4 x = i.c; for (int n = 0; n < 32; ++n) x = sin(x) + 0.5f; if (x.x > 9) discard_fragment(); return x; }", Depth},
    {"depth from the shader", FAR, "fragment FD f(V i [[stage_in]]) { return {i.c, i.at.z * 0.5f}; }", Depth}, {"depth only", FAR, nullptr, DepthOnly}, {"stencil", FULL, FLAT, Stencil},
    {"four samples", FULL, FLAT, Msaa}, {"four samples, depth", FAR, FLAT, MsaaDepth}, {"four samples, a shader each", FULL, "fragment float4 f(V i [[stage_in]], uint s [[sample_id]]) { return i.c * s; }", Msaa},
    {"points of 8 x 8", DOTS, "fragment float4 f(float2 q [[point_coord]]) { return q.xyxy; }", Points}, {"lines", MANY, FLAT, Lines}, {"262144 small triangles", MANY, FLAT, Triangles},
    {"triangles from buffers", FETCH, FLAT, Fetch}, {"triangles with an index", FETCH, FLAT, Indexed}, {"4096 draws", MANY, FLAT, Tiny}, {"4096 draws, a buffer and texture each", MANY, "fragment float4 f(V i [[stage_in]], texture2d<float> t [[texture(0)]], constant float4 &q [[buffer(0)]]) { return t.read(uint2(i.at.xy) & 63) + q; }", States},
    {"4096 draws, indirect", MANY, FLAT, Indirect}, {"4096 draws, a scissor each", MANY, FLAT, Scissor}, {"256 passes of 64 x 64", FULL, FLAT, Passes},
};
static id<MTLTexture> c8, cs, c4[4], dz, m8, mz, zs; static id<MTLBuffer> indices, indirect;

static void draw(id<MTLCommandBuffer> cb, id<MTLRenderPipelineState> pso, int kind, int times)
{
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    const bool ms = kind == Msaa || kind == MsaaDepth, z = kind == Depth || kind == MsaaDepth || kind == DepthOnly;
    if (kind != DepthOnly) {
        d.colorAttachments[0].texture = ms ? m8 : kind == Sixteen ? cs : kind == Four ? c4[0] : kind == Passes ? small : c8;
        d.colorAttachments[0].loadAction = MTLLoadActionClear; d.colorAttachments[0].storeAction = ms ? MTLStoreActionMultisampleResolve : MTLStoreActionStore;
        if (ms) d.colorAttachments[0].resolveTexture = c8;
    }
    if (kind == Four) for (int n = 1; n < 4; ++n) d.colorAttachments[n].texture = c4[n], d.colorAttachments[n].loadAction = MTLLoadActionClear, d.colorAttachments[n].storeAction = MTLStoreActionStore;
    if (z) d.depthAttachment.texture = kind == MsaaDepth ? mz : dz, d.depthAttachment.loadAction = MTLLoadActionClear, d.depthAttachment.storeAction = kind == DepthOnly ? MTLStoreActionStore : MTLStoreActionDontCare;
    if (kind == Stencil) d.stencilAttachment.texture = zs, d.stencilAttachment.loadAction = MTLLoadActionClear, d.stencilAttachment.storeAction = MTLStoreActionDontCare;
    static id<MTLDepthStencilState> less, mark;
    if (!less) {
        MTLDepthStencilDescriptor *s = [MTLDepthStencilDescriptor new]; s.depthCompareFunction = MTLCompareFunctionLess, s.depthWriteEnabled = YES; less = [dev newDepthStencilStateWithDescriptor:s];
        s = [MTLDepthStencilDescriptor new]; s.frontFaceStencil = [MTLStencilDescriptor new]; s.frontFaceStencil.depthStencilPassOperation = MTLStencilOperationIncrementWrap; s.backFaceStencil = s.frontFaceStencil; mark = [dev newDepthStencilStateWithDescriptor:s];
    }
    for (int n = 0; n < times * (kind == Passes ? 256 : 1); ++n) {
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d];
        [e setRenderPipelineState:pso]; [e setFragmentTexture:t8 atIndex:0]; if (z) [e setDepthStencilState:less]; if (kind == Stencil) [e setDepthStencilState:mark];
        switch (kind) {
        case Points: [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:65536]; break;
        case Lines: [e drawPrimitives:MTLPrimitiveTypeLine vertexStart:0 vertexCount:262144]; break;
        case Triangles: [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:262144 * 3]; break;
        case Fetch: case Indexed:
            [e setVertexBuffer:A offset:0 atIndex:0]; [e setVertexBuffer:B offset:0 atIndex:1];
            if (kind == Fetch) [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:262144 * 3];
            else [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:262144 * 3 indexType:MTLIndexTypeUInt32 indexBuffer:indices indexBufferOffset:0];
            break;
        case Tiny: for (int k = 0; k < 4096; ++k) [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:k * 3 vertexCount:3]; break;
        case States: for (int k = 0; k < 4096; ++k) { [e setFragmentBuffer:A offset:k * 256 atIndex:0]; [e setFragmentTexture:many[k & 63] atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:k * 3 vertexCount:3]; } break;
        case Indirect: for (int k = 0; k < 4096; ++k) [e drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:indirect indirectBufferOffset:k * 16]; break;
        case Scissor: for (int k = 0; k < 4096; ++k) { [e setScissorRect:{NSUInteger(k & 63) * 16, NSUInteger(k >> 6) * 16, 16, 16}]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:k * 3 vertexCount:3]; } break;
        case Depth: case MsaaDepth: case DepthOnly: [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:64]; break;
        default: [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:kind == Passes ? 1 : 8];
        }
        [e endEncoding];
    }
}
static std::map<std::string, double> readResults(const char *path, std::vector<std::string> *order)
{
    std::map<std::string, double> all; FILE *f = fopen(path, "r"); char line[512]; if (!f) return all;
    while (fgets(line, sizeof line, f)) { char *t = strchr(line, '\t'); if (!t) continue; *t = 0; all[line] = atof(t + 1); if (order) order->push_back(line); }
    fclose(f); return all;
}
int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc >= 4 && !strcmp(argv[1], "compare")) {
            std::vector<std::string> names; auto a = readResults(argv[2], &names), b = readResults(argv[3], nullptr); const double times = argc > 4 ? atof(argv[4]) : 3;
            std::vector<std::pair<double, std::string>> r; for (auto &n : names) if (a[n] > 0 && b.count(n) && b[n] > 0) r.push_back({b[n] / a[n], n});
            std::sort(r.rbegin(), r.rend()); if (r.empty()) return 1; const double middle = r[r.size() / 2].first;
            for (auto &x : r) printf("%7.2f times  %5.1f of the middle  %-40s %10.4f %10.4f ms%s\n", x.first, x.first / middle, x.second.c_str(), a[x.second], b[x.second], x.first >= middle * times ? "  <<<" : "");
            for (auto &n : names) if (!(b.count(n) && b[n] > 0) || a[n] <= 0) printf("no number: %s\n", n.c_str());
            printf("the middle of %zu: %.2f times\n", r.size(), middle); return 0;
        }
        if (argc == 3 && !strcmp(argv[1], "source")) { for (auto &k : kernels) if (strstr(k.name, argv[2])) printf("// %s\n%s", k.name, source(k).c_str()); return 0; }
        if (argc < 2) return fprintf(stderr, "speedmap OUT [NAMEPART] | compare A B [TIMES] | source NAMEPART\n"), 2;
        dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue]; FILE *out = fopen(argv[1], "w"); const char *part = argc > 2 ? argv[2] : ""; if (!out) return 2;
        const uint32_t bytes = 64 * 1024 * 1024;
        A = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared]; B = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared]; C = [dev newBufferWithLength:bytes / 4 options:MTLResourceStorageModeShared]; D = [dev newBufferWithLength:1024 * 1024 options:MTLResourceStorageModeShared];
        uint32_t x = 1; for (uint32_t n = 0; n < bytes / 4; ++n) ((float *)A.contents)[n] = float((n * 2654435761u) >> 12) / 1048576.0f; for (uint32_t n = 0; n < bytes / 16; ++n) x = x * 1664525u + 1013904223u, ((uint32_t *)C.contents)[n] = x >> 8;
        Args = [dev newBufferWithLength:16 options:MTLResourceStorageModeShared]; *(uint64_t *)Args.contents = B.gpuAddress;
        inBytes = [B newTextureWithDescriptor:[MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:MTLPixelFormatR8Uint width:bytes resourceOptions:MTLResourceStorageModeShared usage:MTLTextureUsageShaderWrite] offset:0 bytesPerRow:bytes];
        const MTLTextureUsage rd = MTLTextureUsageShaderRead, wr = rd | MTLTextureUsageShaderWrite, tg = rd | MTLTextureUsageRenderTarget;
        t8 = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, W, W, 1, 1, 11, tg); tf = texture(MTLPixelFormatRGBA16Float, MTLTextureType2D, W, W, 1, 1, 1, tg); tr = texture(MTLPixelFormatR32Float, MTLTextureType2D, W, W, 1, 1, 1, tg);
        t3 = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType3D, 64, 64, 64, 1, 1, tg); tc = texture(MTLPixelFormatRGBA8Unorm, MTLTextureTypeCube, 256, 256, 1, 1, 1, tg); ta = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2DArray, 256, 256, 1, 8, 1, tg);
        td = texture(MTLPixelFormatDepth32Float, MTLTextureType2D, W, W, 1, 1, 1, tg); big = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, 4096, 4096, 1, 1, 1, tg);
        o8 = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, W, W, 1, 1, 1, wr); of = texture(MTLPixelFormatRGBA16Float, MTLTextureType2D, W, W, 1, 1, 1, wr); orw = texture(MTLPixelFormatR32Float, MTLTextureType2D, W, W, 1, 1, 1, wr);
        c8 = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, W, W, 1, 1, 1, tg); cs = texture(MTLPixelFormatRGBA16Float, MTLTextureType2D, W, W, 1, 1, 1, tg); for (auto &c : c4) c = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, W, W, 1, 1, 1, tg);
        dz = texture(MTLPixelFormatDepth32Float, MTLTextureType2D, W, W, 1, 1, 1, tg); m8 = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2DMultisample, W, W, 1, 1, 1, tg, 4); mz = texture(MTLPixelFormatDepth32Float, MTLTextureType2DMultisample, W, W, 1, 1, 1, tg, 4);
        zs = texture(MTLPixelFormatStencil8, MTLTextureType2D, W, W, 1, 1, 1, tg); small = texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, 64, 64, 1, 1, 1, tg);
        for (int n = 0; n < 64; ++n) many.push_back(texture(MTLPixelFormatRGBA8Unorm, MTLTextureType2D, 64, 64, 1, 1, 1, tg));
        indices = [dev newBufferWithLength:262144 * 12 options:MTLResourceStorageModeShared]; for (uint32_t n = 0; n < 262144 * 3; ++n) ((uint32_t *)indices.contents)[n] = n;
        indirect = [dev newBufferWithLength:4096 * 16 options:MTLResourceStorageModeShared]; for (uint32_t n = 0; n < 4096; ++n) { uint32_t *q = (uint32_t *)indirect.contents + n * 4; q[0] = 3, q[1] = 1, q[2] = n * 3, q[3] = 0; }
        {   // something in the textures: noise by copies, so that no fast clear and no even picture helps
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            auto fill = [&](id<MTLTexture> t, uint32_t w, uint32_t slices, uint32_t depth, uint32_t size) { for (uint32_t s = 0; s < slices; ++s) [e copyFromBuffer:(t == tf || t == tr || t == td) ? A : C sourceOffset:0 sourceBytesPerRow:w * size
                sourceBytesPerImage:depth > 1 ? w * w * size : 0 sourceSize:MTLSizeMake(w, w > 2048 ? 1024 : w, depth) toTexture:t destinationSlice:s destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; };
            fill(t8, W, 1, 1, 4); fill(tf, W, 1, 1, 8); fill(tr, W, 1, 1, 4); fill(td, W, 1, 1, 4); fill(t3, 64, 1, 64, 4); fill(tc, 256, 6, 1, 4); fill(ta, 256, 8, 1, 4); fill(big, 4096, 1, 1, 4); for (auto t : many) fill(t, 64, 1, 1, 4);
            [e generateMipmapsForTexture:t8]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) printf("the textures: %s\n", cb.error.localizedDescription.UTF8String);
        }
        float k4[64]; for (int n = 0; n < 64; ++n) k4[n] = n * 0.01f; const float *constants = k4; int bad = 0;
        auto tell = [&](const char *name, double ms, double compiled, NSString *wrong) {
            bad += wrong != nil; fprintf(out, "%s\t%.5f\t%.1f\t%s\n", name, ms, compiled, wrong ? [wrong stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String : ""); fflush(out);
            if (getenv("SPEEDMAP_SAY")) fprintf(stderr, "done: %s %.3f\n", name, ms); // which case a stopped machine was in: the next one
            if (wrong) printf("%s: %s\n", name, [wrong substringToIndex:MIN(wrong.length, 200ul)].UTF8String); fflush(stdout);
        };
        for (const Compute &k : kernels) @autoreleasepool {
            if (!strstr(k.name, part)) continue;
            NSError *err = nil; const double t0 = CFAbsoluteTimeGetCurrent(); MTLCompileOptions *mo = [MTLCompileOptions new]; mo.languageVersion = MTLLanguageVersion3_1;
            id<MTLLibrary> lib = [dev newLibraryWithSource:@(source(k).c_str()) options:mo error:&err]; id<MTLComputePipelineState> pso = lib ? [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&err] : nil;
            const double compiled = (CFAbsoluteTimeGetCurrent() - t0) * 1e3; if (!pso) { tell(k.name, 0, compiled, err.localizedDescription ?: @"no pipeline"); continue; }
            const bool textures = strstr(k.body, "m[") != nullptr; NSString *wrong = nil;
            const double ms = run([&](id<MTLCommandBuffer> cb, int times) {
                id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pso]; [e setBuffer:A offset:0 atIndex:0]; [e setBuffer:B offset:0 atIndex:1]; [e setBuffer:C offset:0 atIndex:2]; [e setBuffer:D offset:0 atIndex:3]; [e setBytes:constants length:256 atIndex:4];
                [e setBuffer:Args offset:0 atIndex:5]; [e useResource:B usage:MTLResourceUsageWrite]; [e setTexture:inBytes atIndex:11];
                id<MTLTexture> all[] = {t8, tf, tr, t3, tc, ta, td, big, o8, of, orw}; for (int n = 0; n < 11; ++n) [e setTexture:all[n] atIndex:n];
                if (textures) for (int n = 0; n < 64; ++n) [e setTexture:many[n] atIndex:16 + n];
                for (int n = 0; n < times; ++n) [e dispatchThreadgroups:MTLSizeMake(W / 8, W / 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
                [e endEncoding];
            }, &wrong);
            tell(k.name, ms, compiled, wrong);
        }
        for (const Drawn &d : drawn) @autoreleasepool {
            if (!strstr(d.name, part)) continue;
            NSError *err = nil; const double t0 = CFAbsoluteTimeGetCurrent();
            id<MTLLibrary> lib = [dev newLibraryWithSource:[NSString stringWithFormat:@"%s%s\n%s\n", kHead, d.vertex, d.fragment ?: ""] options:nil error:&err]; if (!lib) { tell(d.name, 0, 0, err.localizedDescription); continue; }
            MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:@"v"]; if (d.fragment) p.fragmentFunction = [lib newFunctionWithName:@"f"];
            if (d.kind != DepthOnly) p.colorAttachments[0].pixelFormat = d.kind == Sixteen ? MTLPixelFormatRGBA16Float : MTLPixelFormatRGBA8Unorm; if (d.kind == Four) for (int n = 1; n < 4; ++n) p.colorAttachments[n].pixelFormat = MTLPixelFormatRGBA8Unorm;
            if (d.kind == Depth || d.kind == MsaaDepth || d.kind == DepthOnly) p.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float; if (d.kind == Stencil) p.stencilAttachmentPixelFormat = MTLPixelFormatStencil8;
            if (d.kind == Msaa || d.kind == MsaaDepth) p.rasterSampleCount = 4;
            if (d.kind == Blend) { auto c = p.colorAttachments[0]; c.blendingEnabled = YES, c.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha, c.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha; }
            // Eight layers on top of each other: an M1 draws only the last one of them if it can. What is added up has to be drawn.
            if (d.kind == Eight || d.kind == Sixteen || d.kind == Four || d.kind == Msaa || d.kind == Stencil) for (int n = 0; n < (d.kind == Four ? 4 : 1); ++n) { auto c = p.colorAttachments[n]; c.blendingEnabled = YES, c.sourceRGBBlendFactor = c.destinationRGBBlendFactor = c.sourceAlphaBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOne; }
            p.inputPrimitiveTopology = d.kind == Points ? MTLPrimitiveTopologyClassPoint : d.kind == Lines ? MTLPrimitiveTopologyClassLine : MTLPrimitiveTopologyClassTriangle;
            id<MTLRenderPipelineState> pso = [dev newRenderPipelineStateWithDescriptor:p error:&err]; const double compiled = (CFAbsoluteTimeGetCurrent() - t0) * 1e3; if (!pso) { tell(d.name, 0, compiled, err.localizedDescription ?: @"no pipeline"); continue; }
            NSString *wrong = nil; const double ms = run([&](id<MTLCommandBuffer> cb, int times) { draw(cb, pso, d.kind, times); }, &wrong); tell(d.name, ms, compiled, wrong);
        }
        struct Copy { const char *name; std::function<void(id<MTLBlitCommandEncoder>)> work; } copies[] = {
            {"copy 16 MB of a buffer", [](id<MTLBlitCommandEncoder> e) { [e copyFromBuffer:A sourceOffset:0 toBuffer:B destinationOffset:0 size:16 << 20]; }}, {"copy at odd places", [](id<MTLBlitCommandEncoder> e) { [e copyFromBuffer:A sourceOffset:4 toBuffer:B destinationOffset:12 size:(16 << 20) - 64]; }},
            {"256 copies of 256 bytes", [](id<MTLBlitCommandEncoder> e) { for (int n = 0; n < 256; ++n) [e copyFromBuffer:A sourceOffset:n * 512 toBuffer:B destinationOffset:n * 512 size:256]; }}, {"fill 16 MB", [](id<MTLBlitCommandEncoder> e) { [e fillBuffer:B range:NSMakeRange(0, 16 << 20) value:7]; }},
            {"buffer to texture", [](id<MTLBlitCommandEncoder> e) { [e copyFromBuffer:A sourceOffset:0 sourceBytesPerRow:4096 sourceBytesPerImage:0 sourceSize:MTLSizeMake(1024, 1024, 1) toTexture:c8 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; }},
            {"texture to buffer", [](id<MTLBlitCommandEncoder> e) { [e copyFromTexture:t8 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(1024, 1024, 1) toBuffer:B destinationOffset:0 destinationBytesPerRow:4096 destinationBytesPerImage:0]; }},
            {"texture to texture", [](id<MTLBlitCommandEncoder> e) { [e copyFromTexture:t8 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(1024, 1024, 1) toTexture:c8 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; }},
            {"smaller levels of a texture", [](id<MTLBlitCommandEncoder> e) { [e generateMipmapsForTexture:t8]; }},
        };
        for (auto &c : copies) @autoreleasepool {
            if (!strstr(c.name, part)) continue;
            NSString *wrong = nil; const double ms = run([&](id<MTLCommandBuffer> cb, int times) { id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; for (int n = 0; n < times; ++n) c.work(e); [e endEncoding]; }, &wrong); tell(c.name, ms, 0, wrong);
        }
        fclose(out); printf("%s: %d without a number\n", dev.name.UTF8String, bad); return bad > 0;
    }
}
