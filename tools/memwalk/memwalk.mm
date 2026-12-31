// tools/memwalk: how long does the graphics chip wait for memory, by the size of the range? Each thread walks through a buffer from place to place, and the next
// place is read from the last one, so nothing can be fetched ahead. Steps in the curve are the chip's caches and its table of addresses (TLB).
//   memwalk [MIB]          the largest range (default 256). One thread: ns for a step. 65536 threads: millions of steps a second, places 64 bytes apart in any order,
//                          and the same with only one place in every 4 KB, 64 KB: if that is much slower for the same number of places, it is the addresses.
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o memwalk memwalk.mm && codesign -s - -f memwalk
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <numeric>
#include <vector>
static const char *kSource = R"(#include <metal_stdlib>
using namespace metal;
kernel void walk(const device uint *a [[buffer(0)]], device uint *o [[buffer(1)]], constant uint2 &c [[buffer(2)]], const device uint *from [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    uint at = from[i]; for (uint n = 0; n < c.x; ++n) at = a[at]; o[i & 1023] = at; })";
int main(int argc, char **argv)
{
    @autoreleasepool {
        const size_t most = size_t(argc > 1 ? atoi(argv[1]) : 256) << 20; id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [dev newCommandQueue]; NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&err]; id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"walk"] error:&err]; if (!pso) return 1;
        id<MTLBuffer> a = [dev newBufferWithLength:most options:MTLResourceStorageModeShared], o = [dev newBufferWithLength:4096 options:0], from = [dev newBufferWithLength:65536 * 4 options:0];
        uint32_t *p = (uint32_t *)a.contents; memset(p, 0, most); srandom(1);
        auto chain = [&](size_t range, size_t stride) {                        // one ring through all places
            const uint32_t count = uint32_t(range / stride); std::vector<uint32_t> v(count); std::iota(v.begin(), v.end(), 0u); for (uint32_t n = count - 1; n > 0; --n) std::swap(v[n], v[arc4random_uniform(n + 1)]);
            // a place within its stride that differs, so that not all fall into the same set of a cache
            auto word = [&](uint32_t place) { return uint32_t((place * stride + (stride > 64 ? (place * 2654435761u >> 8) % (stride / 64) * 64 : 0)) / 4); };
            for (uint32_t n = 0; n < count; ++n) p[word(v[n])] = word(v[(n + 1) % count]);
            for (uint32_t n = 0; n < 65536; ++n) ((uint32_t *)from.contents)[n] = word(v[uint64_t(n) * count / 65536]);
        };
        auto run = [&](uint32_t threads, uint32_t steps) { double best = 1e9;
            for (int n = 0; n < 6; ++n) { id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:pso]; [e setBuffer:a offset:0 atIndex:0]; [e setBuffer:o offset:0 atIndex:1]; [e setBuffer:from offset:0 atIndex:3];
                uint32_t c[2] = {steps, 0}; [e setBytes:c length:8 atIndex:2]; [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(std::min(threads, 64u), 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.localizedDescription.UTF8String); exit(1); }
                best = std::min(best, cb.GPUEndTime - cb.GPUStartTime); }
            return best; };
        printf("%s\n   range   one thread     65536 threads, a place every 64 B    every 4 KB    every 64 KB\n", dev.name.UTF8String);
        for (size_t r = 32 << 10; r <= most; r *= 2) {
            chain(r, 64); const double one = run(1, 20000) * 1e9 / 20000, all = 65536.0 * 64 / run(65536, 64) / 1e6; printf("%5zu %s  %7.0f ns   %8.0f M/s", r >> (r < 1 << 20 ? 10 : 20), r < 1 << 20 ? "KB" : "MB", one, all);
            for (size_t s : {size_t(4096), size_t(65536)}) if (r / s >= 256) { chain(r, s); printf("  %14.0f M/s", 65536.0 * 64 / run(65536, 64) / 1e6); }
            printf("\n"); fflush(stdout);
        }
    }
}
