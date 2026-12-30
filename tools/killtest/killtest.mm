// killtest SECONDS MIB: takes MIB of memory for the graphics chip, starts one job there that runs for about SECONDS, and says "running" once it has
// started. tools/live/killtest.sh kills it in the middle of the job and looks whether the memory comes back.
// xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o killtest killtest.mm
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <unistd.h>
int main(int count, char **words)
{
    @autoreleasepool {
        const double seconds = count > 1 ? atof(words[1]) : 4; const size_t mib = count > 2 ? atoi(words[2]) : 1024;
        id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
            "kernel void spin(device uint *out [[buffer(0)]], constant uint &rounds [[buffer(1)]], uint id [[thread_position_in_grid]]) {\n"
            "  uint x = id + out[id]; for (uint i = 0; i < rounds; ++i) x = x * 1664525u + 1013904223u + (x >> 7); out[id] = x; }" options:nil error:&error];
        id<MTLComputePipelineState> pipeline = [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"spin"] error:&error];
        if (!pipeline) return printf("no program: %s\n", error.localizedDescription.UTF8String), 1;
        id<MTLCommandQueue> queue = [device newCommandQueue]; NSMutableArray *held = [NSMutableArray new];
        for (size_t have = 0; have < mib; have += 128) { id<MTLBuffer> b = [device newBufferWithLength:128 << 20 options:MTLResourceStorageModeShared]; memset(b.contents, 1, b.length); [held addObject:b]; }
        id<MTLBuffer> small = [device newBufferWithLength:4 << 20 options:MTLResourceStorageModeShared];
        auto run = [&](uint32_t rounds, bool wait) { id<MTLCommandBuffer> work = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [work computeCommandEncoder];
            [e setComputePipelineState:pipeline]; [e setBuffer:small offset:0 atIndex:0]; [e setBytes:&rounds length:4 atIndex:1]; for (id<MTLBuffer> b in held) [e useResource:b usage:MTLResourceUsageRead];
            [e dispatchThreads:MTLSizeMake(1 << 20, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)]; [e endEncoding]; [work commit]; if (wait) [work waitUntilCompleted];
            return wait ? work.GPUEndTime - work.GPUStartTime : 0.0; };
        run(2000, true); const double one = run(20000, true); const uint32_t rounds = uint32_t(20000 * seconds / one);
        run(rounds, false); usleep(300000); printf("running, about %.1f s (%u rounds, 20000 took %.1f ms), process %d\n", seconds, rounds, one * 1000, getpid()); fflush(stdout);
        sleep(60);
    }
    return 0;
}
