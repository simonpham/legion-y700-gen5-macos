// one: the smallest programs that go through a table of addresses, and what they write. Build like ordertest.mm.
#import <Metal/Metal.h>
#include <cstdio>
static const char *k = R"(
#include <metal_stdlib>
using namespace metal;
struct Table { device uint *from; device uint *to; };
kernel void copyT(constant Table &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.to[i] = t.from[i] + 1u; }
kernel void onlyWrite(constant Table &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.to[i] = i + 100u; }
kernel void onlyRead(constant Table &t [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = t.from[i] + 1u; }
kernel void addr(constant ulong2 &t [[buffer(0)]], device ulong2 *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = t; }
struct Step { uint k, turns, count, pad; };
kernel void withStep(constant Table &t [[buffer(0)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) { t.to[i] = t.from[i] + s.k; }
kernel void withStep1(constant Table &t [[buffer(0)]], constant Step &s [[buffer(1)]], uint i [[thread_position_in_grid]]) { t.to[i] = t.from[i] + s.k; }
)";
int main() { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> Q = [d newCommandQueue]; NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:@(k) options:nil error:&e]; if (!l) { puts(e.description.UTF8String); return 1; }
  for (NSString *n in @[@"copyT", @"onlyWrite", @"onlyRead", @"addr", @"withStep", @"withStep1"]) for (int mode = 0; mode < 3; ++mode) {
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:n] error:&e]; if (!p) { printf("%s: %s\n", n.UTF8String, e.description.UTF8String); continue; }
    id<MTLBuffer> a = [d newBufferWithLength:4096 options:0], b = [d newBufferWithLength:4096 options:0], o = [d newBufferWithLength:4096 options:0], t = [d newBufferWithLength:16 options:0];
    for (int i = 0; i < 1024; ++i) { ((uint32_t *)a.contents)[i] = i * 7; ((uint32_t *)b.contents)[i] = 0xDEAD; ((uint32_t *)o.contents)[i] = 0xBEEF; } ((uint64_t *)t.contents)[0] = a.gpuAddress; ((uint64_t *)t.contents)[1] = b.gpuAddress;
    id<MTLCommandBuffer> c = [Q commandBuffer]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setComputePipelineState:p]; [q useResource:a usage:MTLResourceUsageRead]; [q useResource:b usage:MTLResourceUsageRead | MTLResourceUsageWrite];
    uint32_t st[4] = {5, 0, 1024, 0};
    if (mode == 1) { uint64_t x[2] = {a.gpuAddress, b.gpuAddress}; [q setBytes:x length:16 atIndex:0]; } else [q setBuffer:t offset:0 atIndex:0];
    [q setBuffer:o offset:0 atIndex:1]; if ([n isEqual:@"withStep1"]) [q setBytes:st length:16 atIndex:1]; [q setBytes:st length:16 atIndex:2];
    if (mode == 2) [q dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; else [q dispatchThreadgroups:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [q endEncoding]; [c commit]; [c waitUntilCompleted]; uint32_t *B = (uint32_t *)b.contents, *O = (uint32_t *)o.contents;
    printf("%-10s %d: status %ld, to %x %x %x %x, out %x %x %x %x  (a %llx b %llx) %s\n", n.UTF8String, mode, (long)c.status, B[0], B[1], B[2], B[63], O[0], O[1], O[2], O[3], a.gpuAddress, b.gpuAddress, c.error.localizedDescription.UTF8String ?: "");
  } } }
