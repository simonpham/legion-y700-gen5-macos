// One buffer under two names in one kernel: does a thread that reads through the second name see what it wrote through the first a moment ago?
// Metal marks the buffers of a kernel as not overlapping, so nobody may count on it; this tells what an Apple chip and ours do. ./ownwrites [ROUNDS]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
#define ARGS device uint *o [[buffer(0)]], const device uint *a [[buffer(1)]], device uint *r [[buffer(2)]], constant uint &k [[buffer(3)]], uint i [[thread_position_in_grid]]
kernel void straight(ARGS) { o[i] = i * k; r[i] = a[i]; }
kernel void after(ARGS) { uint was = a[i]; o[i] = i * k + was; r[i] = a[i] - was; }
kernel void moving(ARGS) { uint sum = 0; for (uint j = 0; j < (k & 3) + 4; ++j) { o[i] = i * k + j; sum += a[i] - i * k; } r[i] = sum; }
kernel void fenced(ARGS) { o[i] = i * k; atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst, thread_scope_simdgroup); r[i] = a[i]; }
kernel void barrier(ARGS) { o[i] = i * k; threadgroup_barrier(mem_flags::mem_device); r[i] = a[i]; }
kernel void writable(device uint *o [[buffer(0)]], device uint *a [[buffer(1)]], device uint *r [[buffer(2)]], constant uint &k [[buffer(3)]], uint i [[thread_position_in_grid]]) { o[i] = i * k; r[i] = a[i]; a[i] = 0; }
)";
int main(int argc, char **argv) { @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 50; enum { N = 65536 };
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *e = nil;
    MTLCompileOptions *how = [MTLCompileOptions new]; how.languageVersion = MTLLanguageVersion3_2;       // the fence
    id<MTLLibrary> lib = [dev newLibraryWithSource:kSource options:how error:&e]; if (!lib) { puts(e.description.UTF8String); return 1; }
    id<MTLBuffer> o = [dev newBufferWithLength:N * 4 options:0], r = [dev newBufferWithLength:N * 4 options:0];
    printf("%s, %d rounds of %d threads: how many read the value from before their own write\n", dev.name.UTF8String, rounds, N);
    for (NSString *name in @[@"straight", @"after", @"moving", @"fenced", @"barrier", @"writable"]) {
        id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&e];
        if (!p) { printf("  %-9s %s\n", name.UTF8String, e.description.UTF8String); continue; }
        long old = 0;
        for (int n = 1; n <= rounds; ++n) { @autoreleasepool {
            uint32_t k = n * 7 + 1; id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder];
            [c setComputePipelineState:p]; [c setBuffer:o offset:0 atIndex:0]; [c setBuffer:o offset:0 atIndex:1]; [c setBuffer:r offset:0 atIndex:2]; [c setBytes:&k length:4 atIndex:3];
            [c dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted];
            const uint32_t *v = (const uint32_t *)r.contents; const uint32_t times = (k & 3) + 4, sum = times * (times - 1) / 2;
            for (uint32_t i = 1; i < N; ++i) old += v[i] != ([name isEqualToString:@"moving"] ? sum : i * k);
        } }
        printf("  %-9s %9ld of %ld\n", name.UTF8String, old, (long)rounds * (N - 1));
    }
    return 0; } }
