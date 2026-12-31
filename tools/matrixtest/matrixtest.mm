// tools/matrixtest: the 8x8 matrices of a SIMD group (simdgroup_matrix), which llama.cpp, MLX and parts of Apple's own libraries multiply with, to compare with another Mac's.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal matrixtest.mm -o matrixtest
//   matrixtest OUT [NAMEPART]         the results are compared with: mpstest compare A B [TOLERANCE]
// 32 threads hold a matrix together, two of its numbers each. MATRIXTEST_MATH=safe|relaxed: without fast math.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
// a and b: numbers around 0 in the type of the case; o: 4096 floats; n: 6, g: threadgroup memory; i: thread in the grid, l: in the group, s: in the SIMD group, q: which SIMD group
static NSString *const head = @R"(#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;
template <typename T> using M = simdgroup_matrix<T, 8, 8>;
template <typename T> M<T> filled(T v) { return make_filled_simdgroup_matrix<T, 8, 8>(v); }
#define TEST(A, B, C) typedef A T; typedef B U; typedef C R; kernel void t(device const T *a [[buffer(0)]], device const U *b [[buffer(1)]], device R *o [[buffer(2)]], constant int &n [[buffer(3)]], threadgroup T *g [[threadgroup(0)]], uint i [[thread_position_in_grid]], uint l [[thread_index_in_threadgroup]], uint s [[thread_index_in_simdgroup]], uint q [[simdgroup_index_in_threadgroup]])
)";
struct Test { const char *name, *body; };
static const Test tests[] = {
    {"who holds what", "M<T> m; simdgroup_load(m, a, 8); o[2 * i] = R(m.thread_elements()[0]); o[2 * i + 1] = R(m.thread_elements()[1]);"},
    {"loaded with rows of 11, from column 2 of row 1", "M<T> m; simdgroup_load(m, a, 11, ulong2(2, 1)); o[2 * i] = R(m.thread_elements()[0]); o[2 * i + 1] = R(m.thread_elements()[1]);"},
    {"loaded with rows of 11, from column 2 of row 1, turned", "M<T> m; simdgroup_load(m, a, 11, ulong2(2, 1), true); o[2 * i] = R(m.thread_elements()[0]); o[2 * i + 1] = R(m.thread_elements()[1]);"},
    {"loaded with rows of 3", "M<T> m; simdgroup_load(m, a, 3); o[2 * i] = R(m.thread_elements()[0]); o[2 * i + 1] = R(m.thread_elements()[1]);"},
    {"loaded with rows as long as a number says", "M<T> m; simdgroup_load(m, a + n, ulong(n) * 2 + 1, ulong2(n, 1), n > 9); o[2 * i] = R(m.thread_elements()[0]); o[2 * i + 1] = R(m.thread_elements()[1]);"},
    {"a number on the diagonal", "M<R> m = M<R>(R(a[3])); simdgroup_store(m, o, 8);"}, {"one number everywhere", "simdgroup_store(filled<R>(R(a[3])), o, 8);"},
    {"stored with rows of 13, from column 3 of row 2", "M<R> m; simdgroup_load(m, (device const R *)a, 8); simdgroup_store(m, o, 13, ulong2(3, 2));"}, {"stored with rows of 13, from column 3 of row 2, turned", "M<R> m; simdgroup_load(m, (device const R *)a, 8); simdgroup_store(m, o, 13, ulong2(3, 2), true);"},
    {"product", "M<T> x; M<U> y; M<R> z; simdgroup_load(x, a, 8); simdgroup_load(y, b, 8); simdgroup_multiply(z, x, y); simdgroup_store(z, o, 8);"},
    {"product, turned ones", "M<T> x; M<U> y; M<R> z; simdgroup_load(x, a, 8, ulong2(0), true); simdgroup_load(y, b, 8, ulong2(0), true); simdgroup_multiply(z, x, y); simdgroup_store(z, o, 8);"},
    {"product and sum", "M<T> x; M<U> y; M<R> z = filled<R>(R(0.75)); simdgroup_load(x, a, 8); simdgroup_load(y, b, 8); simdgroup_multiply_accumulate(z, x, y, z); simdgroup_store(z, o, 8);"},
    {"the sum of six products, in a loop", "M<R> z = filled<R>(R(0)); for (int k = 0; k < n; ++k) { M<T> x; M<U> y; simdgroup_load(x, a + 64 * k, 8); simdgroup_load(y, b + 64 * k, 8); simdgroup_multiply_accumulate(z, x, y, z); } simdgroup_store(z, o, 8);"},
    {"six products one after another", "M<R> z = M<R>(R(1)); for (int k = 0; k < n; ++k) { M<U> y; simdgroup_load(y, b + 64 * k, 8); M<R> w; simdgroup_multiply(w, z, y); z = w; } simdgroup_store(z, o, 8);"},
    {"each SIMD group its own", "M<T> x; M<U> y; M<R> z = filled<R>(R(q)); simdgroup_load(x, a + 64 * (i / 32), 8); simdgroup_load(y, b + 64 * (i / 32), 8); simdgroup_multiply_accumulate(z, x, y, z); simdgroup_store(z, o + 64 * (i / 32), 8);"},
    {"the numbers of one thread changed", "M<R> m, k = filled<R>(R(3)); simdgroup_load(m, (device const R *)a, 8); m.thread_elements() = m.thread_elements() * R(0.5) + k.thread_elements(); simdgroup_store(m, o, 8);"},
    {"one of a thread's two numbers changed", "M<R> m; simdgroup_load(m, (device const R *)a, 8); m.thread_elements()[1] = R(s); m.thread_elements()[0] += R(1); simdgroup_store(m, o, 8);"},
    {"from vectors of two", "M<R> m; vec<R, 2> v = vec<R, 2>(R(s), R(s) * R(0.25)); m.thread_elements()[0] = v.x; m.thread_elements()[1] = v.y; simdgroup_store(m, o, 8);"},
    {"added, a bias and nothing below zero", "M<R> m; simdgroup_load(m, (device const R *)a, 8); for (int k = 0; k < 2; ++k) { R v = R(m.thread_elements()[k] - R(0.25)); m.thread_elements()[k] = v > R(0) ? v : R(0); } simdgroup_store(m, o, 8);"},
    {"by way of threadgroup memory", "g[l] = a[l]; g[l + 128] = a[l + 128]; threadgroup_barrier(mem_flags::mem_threadgroup); M<T> x, y; simdgroup_load(x, g, 16); simdgroup_load(y, g + 128, 16, ulong2(8, 0)); simdgroup_store(x, g + 256, 8); threadgroup_barrier(mem_flags::mem_threadgroup); if (q == 0) { simdgroup_store(y, g + 320, 8); } threadgroup_barrier(mem_flags::mem_threadgroup); o[l] = R(g[256 + l]);"},
    {"an array of four", "M<R> z[4]; for (int k = 0; k < 4; ++k) z[k] = filled<R>(R(k)); for (int k = 0; k < n; ++k) { M<T> x; M<U> y; simdgroup_load(x, a + 64 * k, 8); simdgroup_load(y, b + 64 * k, 8); simdgroup_multiply_accumulate(z[k & 3], x, y, z[k & 3]); } for (int k = 0; k < 4; ++k) simdgroup_store(z[k], o + 64 * k, 8);"},
    {"only if", "M<T> x; M<U> y; M<R> z = filled<R>(R(1)); simdgroup_load(x, a, 8); if (n > 5) { simdgroup_load(y, b, 8); simdgroup_multiply_accumulate(z, x, y, z); } else { z = filled<R>(R(2)); } if (n < 5) z = filled<R>(R(4)); simdgroup_store(z, o, 8);"},
    {"one of two", "M<R> x, y; simdgroup_load(x, (device const R *)a, 8); simdgroup_load(y, (device const R *)a + 64, 8); M<R> z = n > 5 ? y : x; simdgroup_store(z, o, 8);"},
    {"as llama.cpp does it", "M<R> mc[8]; for (int k = 0; k < 8; ++k) mc[k] = filled<R>(R(0)); device const T *x = a; device const U *y = b; for (int e = 0; e < n; ++e) { M<T> ma[4]; M<U> mb[2]; for (int k = 0; k < 4; ++k) simdgroup_load(ma[k], x + k * 64, 8, ulong2(0), true); x += 32; for (int k = 0; k < 2; ++k) simdgroup_load(mb[k], y + k * 64, 8); y += 16; for (int k = 0; k < 4; ++k) { simdgroup_multiply_accumulate(mc[k], mb[0], ma[k], mc[k]); simdgroup_multiply_accumulate(mc[4 + k], mb[1], ma[k], mc[4 + k]); } } for (int k = 0; k < 8; ++k) simdgroup_store(mc[k], o + 8 * (k % 4) + 32 * 8 * (k / 4), 32);"},
};
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) { fprintf(stderr, "matrixtest OUT [NAMEPART]\n"); return 2; } const char *only = argc > 2 ? argv[2] : "", *math = getenv("MATRIXTEST_MATH") ?: "fast"; setvbuf(stdout, nullptr, _IOLBF, 0);
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; const uint32_t N = 4096; const int n = 6; FILE *f = fopen(argv[1], "wb"); if (!f) { perror(argv[1]); return 1; } int done = 0, refused = 0;
        const char *const kinds[][3] = {{"float", "float", "float"}, {"half", "half", "half"}, {"half", "half", "float"}, {"float", "half", "float"}, {"half", "float", "half"}, {"bfloat", "bfloat", "bfloat"}, {"bfloat", "bfloat", "float"}};
        auto fill = [&](const char *kind, uint32_t seed) { const bool wide = !strcmp(kind, "float"); id<MTLBuffer> b = [dev newBufferWithLength:N * 4 options:0]; uint32_t s = seed; for (uint32_t i = 0; i < N; ++i) { s = s * 1664525u + 1013904223u; const float v = float(int(s >> 12) - (1 << 19)) / float(1 << 18);
            if (wide) ((float *)b.contents)[i] = v; else if (kind[0] == 'h') ((__fp16 *)b.contents)[i] = __fp16(v); else { uint32_t w; memcpy(&w, &v, 4); ((uint16_t *)b.contents)[i] = uint16_t(w >> 16); } } return b; };
        for (const auto &k : kinds) for (const Test &t : tests) { const std::string name = std::string(t.name) + ", " + k[0] + " " + k[1] + " to " + k[2]; if (!strstr(name.c_str(), only)) continue;
            if (strcmp(k[0], k[2]) && (strstr(t.body, "(device const R *)a") || !strstr(t.body, "M<U>"))) continue;   // the type of a says nothing here
            @autoreleasepool { NSError *e = nil; MTLCompileOptions *op = [MTLCompileOptions new]; op.languageVersion = MTLLanguageVersion3_1; op.mathMode = !strcmp(math, "safe") ? MTLMathModeSafe : !strcmp(math, "relaxed") ? MTLMathModeRelaxed : MTLMathModeFast;
              id<MTLLibrary> lib = [dev newLibraryWithSource:[head stringByAppendingFormat:@"TEST(%s, %s, %s) { %s }\n", k[0], k[1], k[2], t.body] options:op error:&e]; id<MTLComputePipelineState> p = lib ? [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"t"] error:&e] : nil;
              if (!p) { printf("refused %s: %.300s\n", name.c_str(), e.localizedDescription.UTF8String); ++refused; continue; }
              id<MTLBuffer> a = fill(k[0], 5), b = fill(k[1], 99), o = [dev newBufferWithLength:N * 4 options:0]; id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setComputePipelineState:p]; [q setBuffer:a offset:0 atIndex:0]; [q setBuffer:b offset:0 atIndex:1]; [q setBuffer:o offset:0 atIndex:2]; [q setBytes:&n length:4 atIndex:3]; [q setThreadgroupMemoryLength:4096 atIndex:0];
              const NSUInteger wide = strstr(t.body, "i / 32") || strstr(t.body, "g[l") ? 128 : 32; [q dispatchThreadgroups:MTLSizeMake(strstr(t.body, "i / 32") ? 3 : 1, 1, 1) threadsPerThreadgroup:MTLSizeMake(wide, 1, 1)]; [q endEncoding]; [c commit]; [c waitUntilCompleted]; if (c.error) { printf("FAILED %s: %s\n", name.c_str(), c.error.localizedDescription.UTF8String); ++refused; continue; }
              std::vector<float> v(N); for (uint32_t i = 0; i < N; ++i) { if (!strcmp(k[2], "float")) v[i] = ((float *)o.contents)[i]; else if (k[2][0] == 'h') v[i] = ((__fp16 *)o.contents)[i]; else { const uint32_t w = uint32_t(((uint16_t *)o.contents)[i]) << 16; memcpy(&v[i], &w, 4); } }
              const uint32_t len = uint32_t(name.size()); fwrite(&len, 4, 1, f); fwrite(name.data(), 1, len, f); fwrite(&N, 4, 1, f); fwrite(v.data(), 4, N, f); ++done; } }
        fclose(f); printf("%s: %d results, %d refused\n", dev.name.UTF8String, done, refused); return refused != 0;
    }
}
