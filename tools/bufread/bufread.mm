// bufread [PART]: the chip has two ways to read a buffer: as storage (ldib) and as a texture (isam). Our driver takes the second for what cannot change
// while a shader runs, such as `constant` memory. Here every element type is read both ways, in six patterns, a million threads each.
// A line: type and pattern, ms through `device`, ms through `constant`, and whether both read the same.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <vector>
#include <algorithm>
struct Type { const char *name; uint32_t bytes; const char *sum; };
static const Type kTypes[] = {{"uchar", 1, "float(v)"}, {"uchar2", 2, "float(v.x + v.y)"}, {"uchar4", 4, "float(v.x + v.y + v.z + v.w)"}, {"ushort", 2, "float(v)"}, {"ushort2", 4, "float(v.x + v.y)"},
    {"ushort4", 8, "float(v.x + v.y + v.z + v.w)"}, {"half", 2, "v"}, {"half2", 4, "v.x + v.y"}, {"half4", 8, "v.x + v.y + v.z + v.w"}, {"float", 4, "v"}, {"float2", 8, "v.x + v.y"},
    {"packed_float3", 12, "v.x + v.y + v.z"}, {"float4", 16, "v.x + v.y + v.z + v.w"}, {"float4x4", 64, "v[0].x + v[1].y + v[2].z + v[3].w"}};
struct Pattern { const char *name; const char *index; uint32_t reads; };
// `last` is the number of elements in 32 MB less one.
static const Pattern kPatterns[] = {{"its own one", "i & last", 1}, {"its own four", "(i * 4 + n) & last", 4}, {"in order", "(i * 32 + n) & last", 32}, {"beside each other", "(i + n) & last", 32}, {"here and there, 64 KB", "((i * 7919u + n * 2654435761u) >> 8) % (65536 / sizeof(T))", 32},
    {"here and there, 16 MB", "((i * 7919u + n) * 2654435761u >> 4) % (16777216 / sizeof(T))", 8}};
int main(int argc, char **argv) { @autoreleasepool {
    const char *part = argc > 1 ? argv[1] : "";
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue];
    const uint32_t kBytes = 32u << 20, kThreads = 1u << 20;
    id<MTLBuffer> a = [d newBufferWithLength:kBytes options:MTLResourceStorageModeShared], b = [d newBufferWithLength:kThreads * 4 options:MTLResourceStorageModeShared];
    // Halves and floats of any width stay ordinary numbers: every byte pair is a half between 1 and 2.
    for (uint32_t n = 0; n < kBytes / 2; ++n) ((uint16_t *)a.contents)[n] = uint16_t(0x3c00u | ((n * 2654435761u) >> 22));
    printf("%-40s %9s %9s\n", d.name.UTF8String, "device", "constant");
    int wrong = 0, cases = 0;
    for (const Type &t : kTypes) for (const Pattern &p : kPatterns) {
        NSString *name = [NSString stringWithFormat:@"%s, %s", t.name, p.name];
        if (*part && !strstr(name.UTF8String, part)) continue;
        double best[2] = {1e9, 1e9}; std::vector<float> got[2];
        for (int way = 0; way < 2; ++way) {
            NSString *src = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\ntypedef %s T;\nkernel void k(%s T *a [[buffer(0)]], device float *b [[buffer(1)]], constant uint &last [[buffer(2)]], uint i [[thread_position_in_grid]]) {\n"
                "float s = 0; for (uint n = 0; n < %u; ++n) { T v = a[%s]; s += %s; } b[i] = s; }\n", t.name, way ? "constant" : "const device", p.reads, p.index, t.sum];
            NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e];
            id<MTLComputePipelineState> s = l ? [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e] : nil;
            if (!s) { printf("%s: %s\n", name.UTF8String, e.localizedDescription.UTF8String); return 1; }
            const uint32_t last = kBytes / t.bytes - 1;
            uint32_t mask = 1; while (mask * 2 - 1 <= last) mask *= 2; mask -= 1;
            for (int round = 0; round < 6; ++round) {
                id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [c computeCommandEncoder];
                [x setComputePipelineState:s]; [x setBuffer:a offset:0 atIndex:0]; [x setBuffer:b offset:0 atIndex:1]; [x setBytes:&mask length:4 atIndex:2];
                for (int k = 0; k < 4; ++k) [x dispatchThreads:MTLSizeMake(kThreads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                [x endEncoding]; [c commit]; [c waitUntilCompleted];
                best[way] = std::min(best[way], (c.GPUEndTime - c.GPUStartTime) * 1e3 / 4);
            }
            got[way].assign((float *)b.contents, (float *)b.contents + kThreads);
        }
        const bool same = !memcmp(got[0].data(), got[1].data(), kThreads * 4); ++cases; wrong += !same;
        printf("%-40s %9.3f %9.3f  %5.2f%s\n", name.UTF8String, best[0], best[1], best[0] / best[1], same ? "" : "  DIFFERENT"); fflush(stdout);
    }
    printf("%d of %d cases read something else the other way\n", wrong, cases); return wrong ? 1 : 0;
} }
