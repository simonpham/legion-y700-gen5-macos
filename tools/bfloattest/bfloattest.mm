// tools/bfloattest: calculations with bfloat, the 16-bit number of neural networks (MPSGraph, Core ML, PyTorch), to compare with another Mac's to the last bit.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal bfloattest.mm -o bfloattest
//   bfloattest OUT [NAMEPART]     bfloattest compare A B
// Every pattern of a bfloat, and 65536 floats: on, just beside and halfway between two bfloats, tiny, huge, infinite and no number.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

static NSString *const head = @R"(#include <metal_stdlib>
using namespace metal;
struct U { uint n; };
constant bfloat table[8] = {0.5bf, -1.25bf, 3.0bf, 0.1bf, -7.0bf, 1e30bf, 1e-30bf, 0.0bf};
constant bfloat4 wide[2] = {bfloat4(0.5bf, -1.25bf, 3.0bf, 0.1bf), bfloat4(1.0bf, 2.0bf, 4.0bf, 8.0bf)};
inline uint3 bits(bfloat3 v) { return uint3(as_type<ushort3>(v)); }
inline uint4 bits(bfloat4 v) { return uint4(as_type<ushort4>(v)); }
inline uint bits(bfloat v) { return uint(as_type<ushort>(v)); }
#define TEST kernel void t(device const bfloat *a [[buffer(0)]], device const float *f [[buffer(1)]], device const bfloat *b [[buffer(2)]], device const int *w [[buffer(3)]], device const half *h [[buffer(4)]], device uint *o [[buffer(5)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], threadgroup bfloat *g [[threadgroup(0)]])
)";
struct T { const char *name, *body; };
static const T tests[] = {
    {"to float", "o[i] = as_type<uint>(float(a[i]));"}, {"from float", "o[i] = bits(bfloat(f[i]));"}, {"from float, 4 at once", "uint k = i & ~3u; o[i] = bits(bfloat4(float4(f[k], f[k + 1], f[k + 2], f[k + 3])))[i & 3];"},
    {"to half", "o[i] = uint(as_type<ushort>(half(a[i])));"}, {"from half", "o[i] = bits(bfloat(h[i]));"}, {"to int", "o[i] = uint(int(a[i]));"}, {"to uint", "o[i] = uint(a[i]);"}, {"to short", "o[i] = uint(int(short(a[i])));"}, {"to uchar", "o[i] = uint(uchar(a[i]));"}, {"to char", "o[i] = uint(int(char(a[i])));"}, {"to bool", "o[i] = uint(bool(a[i]));"},
    {"from int", "o[i] = bits(bfloat(w[i]));"}, {"from uint", "o[i] = bits(bfloat(uint(w[i])));"}, {"from short", "o[i] = bits(bfloat(short(w[i])));"}, {"from uchar", "o[i] = bits(bfloat(uchar(w[i])));"}, {"from char", "o[i] = bits(bfloat(char(w[i])));"}, {"from bool", "o[i] = bits(bfloat(bool(w[i] & 1)));"},
    {"sum", "o[i] = bits(a[i] + b[i]);"}, {"difference", "o[i] = bits(a[i] - b[i]);"}, {"product", "o[i] = bits(a[i] * b[i]);"}, {"quotient", "o[i] = bits(a[i] / b[i]);"}, {"negative", "o[i] = bits(-a[i]);"}, {"with a number", "o[i] = bits(a[i] * 3.0bf + 128.0bf);"},
    {"comparisons", "o[i] = uint(a[i] < b[i]) | uint(a[i] <= b[i]) << 1 | uint(a[i] > b[i]) << 2 | uint(a[i] >= b[i]) << 3 | uint(a[i] == b[i]) << 4 | uint(a[i] != b[i]) << 5;"}, {"one of two", "o[i] = bits(select(a[i], b[i], (i & 5) == 1));"}, {"one of two, by comparison", "o[i] = bits(a[i] < b[i] ? a[i] : b[i]);"},
    {"4 at once", "uint k = i & ~3u; bfloat4 x = *(device const bfloat4 *)(a + k), y = *(device const bfloat4 *)(b + k); o[i] = bits(x * y - x.wzyx)[i & 3];"}, {"3 packed", "uint k = min(i / 3 * 3, 65532u); packed_bfloat3 p = *(device const packed_bfloat3 *)(a + k); o[i] = bits(bfloat3(p) + bfloat3(1.0bf))[i % 3];"},
    {"added up in a loop", "bfloat s = 0.0bf; for (uint k = 0; k < (i & 31); ++k) s += b[(i + k) & 65535]; o[i] = bits(s);"}, {"largest in a loop", "bfloat4 m = bfloat4(-1e30bf); for (uint k = 0; k < (i & 31); ++k) { bfloat4 v = bfloat4(b[(i + k) & 65535], b[(i + 2 * k) & 65535], a[(i + k) & 65535], bfloat(k)); m = select(m, v, v > m); } o[i] = bits(m[i & 3]);"},
    {"a table", "o[i] = bits(table[i & 7]) | bits(wide[(i >> 3) & 1][(i >> 4) & 3]) << 16;"}, {"an array of its own", "bfloat q[16]; for (uint k = 0; k < 16; ++k) q[k] = a[(i + k) & 65535]; for (uint k = 0; k < 4; ++k) q[(i + k) & 15] = bfloat(k); o[i] = bits(q[(i >> 4) & 15]);"},
    {"threadgroup memory", "g[l] = a[i]; threadgroup_barrier(mem_flags::mem_threadgroup); o[i] = bits(g[l ^ 1]);"}, {"stored and loaded", "((device bfloat *)o)[2 * i] = a[i]; ((device bfloat *)o)[2 * i + 1] = bfloat(f[i]);"}, {"in a struct", "struct S { bfloat x; bfloat2 y; half z; }; S s = {a[i], bfloat2(b[i], 1.0bf), h[i]}; if (i & 1) { S t = {b[i], bfloat2(2.0bf, a[i]), 0.0h}; s = t; } o[i] = bits(s.x) ^ bits(s.y.x) << 8 ^ bits(s.y.y) << 16 ^ uint(as_type<ushort>(s.z));"},
};
typedef std::map<std::string, std::vector<uint32_t>> Results;
static Results load(const char *p) { Results r; FILE *f = fopen(p, "rb"); if (!f) { perror(p); exit(2); } uint32_t n, m; while (fread(&n, 4, 1, f) == 1) { std::string s(n, 0); fread(&s[0], 1, n, f); fread(&m, 4, 1, f); std::vector<uint32_t> v(m); fread(v.data(), 4, m, f); r[s] = v; } fclose(f); return r; }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 4 && !strcmp(argv[1], "compare")) { const Results a = load(argv[2]), b = load(argv[3]); int bad = 0; for (auto &[n, v] : a) { auto it = b.find(n); if (it == b.end()) continue; size_t d = 0, first = 0; for (size_t i = 0; i < v.size(); ++i) if (v[i] != it->second[i]) { if (!d) first = i; ++d; } if (d) { ++bad; printf("%-38s %6zu of %zu differ, first at %zu: %08x and %08x\n", n.c_str(), d, v.size(), first, v[first], it->second[first]); } } printf("%d of %zu cases differ\n", bad, a.size()); return bad != 0; }
        if (argc < 2) { fprintf(stderr, "bfloattest OUT [NAMEPART] | compare A B\n"); return 2; } const char *only = argc > 2 ? argv[2] : "";
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; const uint32_t N = 65536;
        id<MTLBuffer> a = [dev newBufferWithLength:N * 2 options:0], f = [dev newBufferWithLength:N * 4 options:0], b = [dev newBufferWithLength:N * 2 options:0], w = [dev newBufferWithLength:N * 4 options:0], h = [dev newBufferWithLength:N * 2 options:0], o = [dev newBufferWithLength:N * 4 options:0];
        uint32_t s = 7; auto next = [&] { s = s * 1664525u + 1013904223u; return s >> 8 ^ s << 13; };
        for (uint32_t i = 0; i < N; ++i) { ((uint16_t *)a.contents)[i] = uint16_t(i); ((uint16_t *)h.contents)[i] = uint16_t(i); const uint32_t r = next(); static const uint32_t low[8] = {0, 1, 0x7fff, 0x8000, 0x8001, 0xffff, 0x4000, 0}; ((uint32_t *)f.contents)[i] = i << 16 | ((i & 7) == 7 ? r & 0xffff : low[(i ^ i >> 3) & 7]); ((uint16_t *)b.contents)[i] = uint16_t((r & 3) == 0 ? r >> 8 : (0x3f80 + (int(r >> 8 & 0x7ff) - 1024)) | (r >> 20 & 1) << 15); ((int32_t *)w.contents)[i] = int32_t(next()) >> (i % 31); }
        FILE *out = fopen(argv[1], "wb"); if (!out) { perror(argv[1]); return 1; } int done = 0, refused = 0;
        for (const T &t : tests) for (int fast = 0; fast < 2; ++fast) { const std::string n = std::string(t.name) + (fast ? ", fast" : ", exact"); if (!strstr(n.c_str(), only)) continue;
            NSError *e = nil; MTLCompileOptions *op = [MTLCompileOptions new]; op.languageVersion = MTLLanguageVersion3_1; op.mathMode = fast ? MTLMathModeFast : MTLMathModeSafe;
            id<MTLLibrary> l = [dev newLibraryWithSource:[head stringByAppendingFormat:@"TEST { %s }\n", t.body] options:op error:&e]; id<MTLComputePipelineState> p = l ? [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"t"] error:&e] : nil;
            if (!p) { printf("refused %s: %s\n", n.c_str(), e.localizedDescription.UTF8String); ++refused; continue; }
            memset(o.contents, 0xa5, N * 4); id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:p]; int at = 0; for (id<MTLBuffer> x in @[a, f, b, w, h, o]) [k setBuffer:x offset:0 atIndex:at++]; [k setThreadgroupMemoryLength:128 atIndex:0];
            [k dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [k endEncoding]; [c commit]; [c waitUntilCompleted]; if (c.error) { printf("FAILED %s: %s\n", n.c_str(), c.error.localizedDescription.UTF8String); ++refused; continue; }
            const uint32_t len = uint32_t(n.size()); fwrite(&len, 4, 1, out); fwrite(n.data(), 1, len, out); fwrite(&N, 4, 1, out); fwrite(o.contents, 4, N, out); ++done; }
        fclose(out); printf("%s: %d cases, %d refused\n", dev.name.UTF8String, done, refused); return refused != 0;
    }
}
