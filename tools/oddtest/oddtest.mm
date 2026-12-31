// tools/oddtest: loads and stores at addresses that are no multiple of the type's size. Metal's language forbids them, Apple's own kernels do them all the same
// (f16MatrixMultiplyNN_aligned writes a half4 into rows of 34 bytes), to compare with another Mac's.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal oddtest.mm -o oddtest
//   oddtest OUT [NAMEPART]         the results are compared with: mpstest compare A B
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
static NSString *const head = @R"(#include <metal_stdlib>
using namespace metal;
#define ARGS const device uchar *a [[buffer(0)]], device uchar *o [[buffer(1)]], constant uchar *c [[buffer(2)]], constant uint &odd [[buffer(3)]], threadgroup uchar *t [[threadgroup(0)]], uint i [[thread_position_in_grid]]
#define AT(S, P) (reinterpret_cast<S>(P))
)";
struct Way { const char *name, *body; };   // T: the type; 32 threads, each at 64 bytes of its own; odd: the bytes the address is off by
static const Way ways[] = {
    {"load", "*AT(device T *, o + i * 64) = *AT(const device T *, a + i * 64 + odd);"},
    {"load of a constant", "*AT(device T *, o + i * 64) = *AT(constant T *, c + i * 64 + odd);"},
    {"store", "*AT(device T *, o + i * 64 + odd) = *AT(const device T *, a + i * 64);"},
    {"both", "*AT(device T *, o + i * 64 + odd) = *AT(const device T *, a + i * 64 + odd);"},
    {"two neighbours, load", "const device T *p = AT(const device T *, a + i * 64 + odd); device T *q = AT(device T *, o + i * 64); T x = p[0], y = p[1]; q[0] = y; q[1] = x;"},
    {"two neighbours, store", "const device T *p = AT(const device T *, a + i * 64); device T *q = AT(device T *, o + i * 64 + odd); T x = p[0], y = p[1]; q[0] = x; q[1] = y;"},
    {"rows of an odd length", "const device T *p = AT(const device T *, a + i * 64); device T *q = AT(device T *, o + ulong(i) * (32 + odd)); T x = p[0], y = p[1]; q[0] = x; q[1] = y;"},
    {"threadgroup memory, store", "for (uint k = 0; k < 64; ++k) t[i * 64 + k] = 0xee; *AT(threadgroup T *, t + i * 64 + odd) = *AT(const device T *, a + i * 64); threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 64; ++k) o[i * 64 + k] = t[i * 64 + k];"},
    {"threadgroup memory, load", "for (uint k = 0; k < 64; ++k) t[i * 64 + k] = a[i * 64 + k]; threadgroup_barrier(mem_flags::mem_threadgroup); *AT(device T *, o + i * 64) = *AT(threadgroup T *, t + i * 64 + odd);"},
};
static const char *const types[] = {"ushort", "half", "uint", "float", "ulong", "uchar2", "uchar4", "ushort2", "half2", "half3", "half4", "uint2", "float2", "float3", "float4", "packed_half4", "packed_float3"};
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) { fprintf(stderr, "oddtest OUT [NAMEPART]\n"); return 2; } const char *only = argc > 2 ? argv[2] : ""; setvbuf(stdout, nullptr, _IOLBF, 0);
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; FILE *f = fopen(argv[1], "wb"); if (!f) { perror(argv[1]); return 1; } const uint32_t bytes = 32 * 64 + 64; int done = 0, refused = 0;
        for (const Way &w : ways) for (const char *type : types) { const std::string kind = std::string(w.name) + ", " + type; NSError *e = nil; if (!strstr((kind + ", 99 off").c_str(), only) && !strstr(only, kind.c_str())) continue;
            NSString *src = [head stringByAppendingFormat:@"typedef %s T; kernel void t(ARGS) { %s }\n", type, w.body]; id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&e];
            id<MTLComputePipelineState> p = lib ? [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"t"] error:&e] : nil; if (!p) { printf("refused %s: %.300s\n", kind.c_str(), e.localizedDescription.UTF8String); ++refused; continue; }
            for (uint32_t odd = 0; odd < 16; ++odd) { const std::string name = kind + ", " + std::to_string(odd) + " off"; if (!strstr(name.c_str(), only)) continue;
                id<MTLBuffer> a = [dev newBufferWithLength:bytes options:0], o = [dev newBufferWithLength:bytes options:0]; for (uint32_t i = 0; i < bytes; ++i) ((uint8_t *)a.contents)[i] = uint8_t(i * 7 + (i >> 6) * 13 + 1) & 0x7b; memset(o.contents, 0xee, bytes);
                id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [b computeCommandEncoder]; [q setComputePipelineState:p]; [q setBuffer:a offset:0 atIndex:0]; [q setBuffer:o offset:0 atIndex:1]; [q setBuffer:a offset:0 atIndex:2]; [q setBytes:&odd length:4 atIndex:3]; [q setThreadgroupMemoryLength:4096 atIndex:0];
                [q dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)]; [q endEncoding]; [b commit]; [b waitUntilCompleted]; if (b.error) { printf("FAILED %s: %s\n", name.c_str(), b.error.localizedDescription.UTF8String); ++refused; continue; }
                std::vector<float> v(bytes); for (uint32_t i = 0; i < bytes; ++i) v[i] = ((uint8_t *)o.contents)[i]; const uint32_t len = uint32_t(name.size()); fwrite(&len, 4, 1, f); fwrite(name.data(), 1, len, f); fwrite(&bytes, 4, 1, f); fwrite(v.data(), 4, bytes, f); ++done; } }
        fclose(f); printf("%s: %d results, %d refused\n", dev.name.UTF8String, done, refused); return refused != 0;
    }
}
