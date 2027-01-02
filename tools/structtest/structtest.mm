// structtest: copies and clears of whole structs in shaders (llvm.memcpy, memmove, memset), compared byte by byte with what the processor expects. Structs of 5, 6, 10, 80 and
// 6000 bytes, each at 64 places next to each other, in buffers, in a group's memory and in a thread's own. What lies between and behind them must stay as it was.
// A compiler that copies in whole words writes a struct of 6 bytes beside its place; one that clears byte by byte takes ten times as long (the last lines show the time).
// Build: xcrun clang++ -arch arm64 -std=c++20 -fobjc-arc -O2 -framework Foundation -framework Metal structtest.mm -o structtest. Ends with exit 0 and "0 of N wrong".
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <string>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Five { uchar a[5]; }; struct Six { ushort a[3]; }; struct Ten { ushort a[5]; }; struct Light { float3 pos; float range; float4 colour; uint kind; float a[7]; }; struct Big { float a[1500]; };
struct Odd { uchar head; Five five; uchar tail; };
#define EACH(X) X(Five) X(Six) X(Ten) X(Light) X(Big) X(Odd)
#define KERNELS(T) \
kernel void copy##T(device T *o [[buffer(0)]], device const T *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { if (t % 3 != 2) o[t] = i[t]; } \
kernel void clear##T(device T *o [[buffer(0)]], device const T *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { if (t % 3 != 2) o[t] = T{}; } \
kernel void other##T(device T *o [[buffer(0)]], device const T *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { if (t % 3 != 2) o[t] = i[63 - t]; }
#define GROUPS(T) \
kernel void group##T(device T *o [[buffer(0)]], device const T *i [[buffer(1)]], threadgroup T *g [[threadgroup(0)]], uint t [[thread_position_in_grid]]) { g[t] = i[t]; threadgroup_barrier(mem_flags::mem_threadgroup); if (t % 3 != 2) o[t] = g[(t + 1) & 63]; } \
kernel void own##T(device T *o [[buffer(0)]], device const T *i [[buffer(1)]], uint t [[thread_position_in_grid]]) { T a = i[t], b = i[(t + 7) & 63]; if (t & 1) a = b; if (t % 3 != 2) o[t] = a; }
EACH(KERNELS)
GROUPS(Five) GROUPS(Six) GROUPS(Ten) GROUPS(Light) GROUPS(Odd)
)";
int main() { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
  id<MTLLibrary> lib = [d newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("FAILED: %s\n", e.localizedDescription.UTF8String); return 2; }
  id<MTLCommandQueue> q = [d newCommandQueue]; int wrong = 0, all = 0; printf("%s\n", d.name.UTF8String);
  struct Type { const char *name; size_t size; } types[] = {{"Five", 5}, {"Six", 6}, {"Ten", 10}, {"Light", 80}, {"Big", 6000}, {"Odd", 7}};
  for (const Type &t : types) for (const char *what : {"copy", "clear", "other", "group", "own"}) {
    const std::string name = std::string(what) + t.name; if (![lib.functionNames containsObject:@(name.c_str())]) continue;
    ++all; id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@(name.c_str())] error:&e];
    if (!p) { ++wrong; printf("WRONG %-11s refused: %s\n", name.c_str(), e.localizedDescription.UTF8String); continue; }
    const size_t n = t.size * 64, room = n + 64; id<MTLBuffer> in = [d newBufferWithLength:room options:MTLResourceStorageModeShared], out = [d newBufferWithLength:room options:MTLResourceStorageModeShared];
    uint8_t *i = (uint8_t *)in.contents, *o = (uint8_t *)out.contents; std::vector<uint8_t> want(room);
    for (size_t k = 0; k < room; ++k) { i[k] = uint8_t(k * 37 + (k >> 8) * 11 + 1); o[k] = want[k] = uint8_t(0xA5 ^ (k * 3)); }
    for (size_t k = 0; k < 64; ++k) if (k % 3 != 2) {
      const size_t from = *what == 'g' ? (k + 1) & 63 : !strcmp(what, "other") ? 63 - k : !strcmp(what, "own") && (k & 1) ? (k + 7) & 63 : k;
      if (!strcmp(what, "clear")) memset(&want[k * t.size], 0, t.size); else memcpy(&want[k * t.size], i + from * t.size, t.size);
    }
    id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:p]; [k setBuffer:out offset:0 atIndex:0]; [k setBuffer:in offset:0 atIndex:1];
    if (*what == 'g') [k setThreadgroupMemoryLength:(t.size * 64 + 15) / 16 * 16 atIndex:0];
    [k dispatchThreads:MTLSizeMake(64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [k endEncoding]; [c commit]; [c waitUntilCompleted];
    size_t bad = 0, first = 0; for (size_t b = 0; b < room; ++b) if (o[b] != want[b] && !bad++) first = b;
    if (c.error || bad) { ++wrong; printf("WRONG %-11s %zu of %zu bytes, the first one in struct %zu, byte %zu: %u instead of %u %s\n", name.c_str(), bad, room, first / t.size, first % t.size, o[first], want[first], c.error ? c.error.localizedDescription.UTF8String : ""); }
  }
  // How long: a million structs of 80 bytes.
  const NSUInteger many = 1 << 20; id<MTLBuffer> a = [d newBufferWithLength:many * 80 options:MTLResourceStorageModeShared], b = [d newBufferWithLength:many * 80 options:MTLResourceStorageModeShared];
  for (NSString *name in @[@"clearLight", @"copyLight"]) { id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&e]; if (!p) continue; double best = 1e9;
    for (int r = 0; r < 12; ++r) { id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:p]; [k setBuffer:a offset:0 atIndex:0]; [k setBuffer:b offset:0 atIndex:1];
      [k dispatchThreads:MTLSizeMake(many, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [k endEncoding]; [c commit]; [c waitUntilCompleted]; best = MIN(best, c.GPUEndTime - c.GPUStartTime); }
    printf("%s: a million structs of 80 bytes in %.2f ms\n", name.UTF8String, best * 1e3); }
  printf("%d of %d wrong\n", wrong, all); return wrong != 0;
}}
