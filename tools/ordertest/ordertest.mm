// ordertest [ROUNDS=6]: does work that depends on earlier work wait for it? Every case is a chain in which each step needs the whole result of the one before,
// and every second step is slow, so that a missing wait shows as a wrong number. The right answer is calculated on the processor.
//   compute: 24 steps in one serial encoder; each reads what the step before wrote. The buffers are named in different ways: bound, through argument tables,
//   by address, in a heap, declared once with useResource. Metal promises the order for all of them (serial dispatch, tracked or declared resources).
//   WAIT=1 adds a barrier for buffers after every step, WAIT=2 one for buffers and textures; STEPS=N takes another number of steps.
//   shapes:  many shapes over the same pixels in ONE draw, each calculates with the color below it ([[color(0)]] read in the shader). Metal promises their order.
// clang++ -std=c++17 -fobjc-arc -O2 -arch arm64e -mmacosx-version-min=26.0 -framework Metal -framework Foundation ordertest.mm -o ordertest
#import <Metal/Metal.h>
#include <vector>
#include <cstdio>
#include <cstdlib>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Table { device uint *from; device uint *to; };
struct TexTable { texture2d<uint, access::read> from; texture2d<uint, access::write> to; };
static uint slow(uint v, uint turns) { for (uint i = 0; i < turns; ++i) v = (v ^ (v >> 7)) * 0x9E3779B1u + i; return v; }
static uint next(uint a, uint b, uint k, uint i) { return (a * 3u + (b ^ k)) + i; }
struct Step { uint k, turns, count, pad; };
#define BODY(from, to) uint a = from[i], b = from[(i + 4097u) % s.count]; uint w = slow(i, s.turns); to[i] = next(a, b, s.k, i) + (w == 0x12345u && a == 0x54321u ? 1u : 0u);
kernel void direct(device uint *from [[buffer(0)]], device uint *to [[buffer(1)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) { BODY(from, to) }
kernel void table(constant Table &t [[buffer(0)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) { BODY(t.from, t.to) }
kernel void fromTable(constant Table &t [[buffer(0)]], device uint *to [[buffer(1)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) { BODY(t.from, to) }
kernel void toTable(constant Table &t [[buffer(0)]], device uint *from [[buffer(1)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) { BODY(from, t.to) }
kernel void texTable(constant TexTable &t [[buffer(0)]], constant Step &s [[buffer(2)]], uint i [[thread_position_in_grid]]) {
  uint2 p(i & 255u, i >> 8), q((i + 4097u) % s.count & 255u, ((i + 4097u) % s.count) >> 8);
  uint a = t.from.read(p).x, b = t.from.read(q).x; uint w = slow(i, s.turns);
  t.to.write(uint4(next(a, b, s.k, i) + (w == 0x12345u && a == 0x54321u ? 1u : 0u)), p); }
struct V { float4 at [[position]]; float k [[flat]]; };
vertex V shape(uint v [[vertex_id]], uint n [[instance_id]]) {
  V o; uint t = v / 3u + n * 64u; float2 c[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
  o.at = float4(c[v % 3u], 0, 1); o.k = float(t % 7u + 1u); return o; }
fragment uint4 over(V in [[stage_in]], uint4 below [[color(0)]]) { uint k = uint(in.k); return (below * 5u + uint4(k, k + 1u, k + 2u, k + 3u)) & 0xFFFFu; }
)";
struct Step { uint32_t k, turns, count, pad; };
static uint32_t nextOf(uint32_t a, uint32_t b, uint32_t k, uint32_t i) { return (a * 3u + (b ^ k)) + i; }
int main(int argc, char **argv) {
  @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 6, wait = getenv("WAIT") ? atoi(getenv("WAIT")) : 0; const uint32_t count = 65536, steps = getenv("STEPS") ? atoi(getenv("STEPS")) : 24;
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("%s\n", e.description.UTF8String); return 2; }
    auto pipe = [&](NSString *n) { NSError *x = nil; auto p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&x]; if (!p) printf("%s: %s\n", n.UTF8String, x.description.UTF8String); return p; };
    id<MTLComputePipelineState> direct = pipe(@"direct"), table = pipe(@"table"), fromTable = pipe(@"fromTable"), toTable = pipe(@"toTable"), texTable = pipe(@"texTable");
    std::vector<uint32_t> want(count), tmp(count); for (uint32_t i = 0; i < count; ++i) want[i] = i * 7u;
    for (uint32_t s = 0; s < steps; ++s) { for (uint32_t i = 0; i < count; ++i) tmp[i] = nextOf(want[i], want[(i + 4097u) % count], s * 77u + 5u, i); want.swap(tmp); }
    const char *names[] = {"bound buffers", "argument tables, declared once", "argument tables, declared before each step", "one table by address (setBytes)", "written through a table, read bound",
                           "written bound, read through a table", "buffers of a heap, useHeap", "textures in a table, declared once", "concurrent encoder with a barrier for buffers", "tables, each step from an indirect buffer"};
    int bad = 0;
    for (int c = 0; c < 10; ++c) {
      uint64_t wrong = 0; int failed = 0;
      for (int r = 0; r < rounds; ++r) @autoreleasepool {
        id<MTLBuffer> b[2]; id<MTLHeap> heap = nil; id<MTLTexture> x[2] = {nil, nil};
        if (c == 6) { MTLHeapDescriptor *h = [MTLHeapDescriptor new]; h.size = 4 << 20; h.storageMode = MTLStorageModeShared; h.hazardTrackingMode = MTLHazardTrackingModeTracked; heap = [dev newHeapWithDescriptor:h]; }
        for (int i = 0; i < 2; ++i) b[i] = heap ? [heap newBufferWithLength:count * 4 options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeTracked] : [dev newBufferWithLength:count * 4 options:MTLResourceStorageModeShared];
        for (uint32_t i = 0; i < count; ++i) { ((uint32_t *)b[0].contents)[i] = i * 7u; ((uint32_t *)b[1].contents)[i] = 0xDEADu; }
        if (c == 7) for (int i = 0; i < 2; ++i) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:256 height:256 mipmapped:NO];
          d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; d.storageMode = MTLStorageModeShared; x[i] = [dev newTextureWithDescriptor:d]; [x[i] replaceRegion:MTLRegionMake2D(0, 0, 256, 256) mipmapLevel:0 withBytes:b[i].contents bytesPerRow:1024]; }
        id<MTLBuffer> t[2]; for (int i = 0; i < 2; ++i) { t[i] = [dev newBufferWithLength:16 options:MTLResourceStorageModeShared];
          if (c == 7) { MTLResourceID *p = (MTLResourceID *)t[i].contents; p[0] = x[i].gpuResourceID; p[1] = x[1 - i].gpuResourceID; } else { uint64_t *p = (uint64_t *)t[i].contents; p[0] = b[i].gpuAddress; p[1] = b[1 - i].gpuAddress; } }
        id<MTLBuffer> ind = [dev newBufferWithLength:12 options:MTLResourceStorageModeShared]; uint32_t groups[3] = {count / 64, 1, 1}; memcpy(ind.contents, groups, 12);
        id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [cb computeCommandEncoderWithDispatchType:c == 8 ? MTLDispatchTypeConcurrent : MTLDispatchTypeSerial];
        const MTLResourceUsage rw = MTLResourceUsageRead | MTLResourceUsageWrite;
        if (c == 7) { [q useResource:x[0] usage:rw]; [q useResource:x[1] usage:rw]; } else if (c == 6) [q useHeap:heap]; else if (c != 0 && c != 2) { [q useResource:b[0] usage:rw]; [q useResource:b[1] usage:rw]; }
        for (uint32_t s = 0; s < steps; ++s) {
          const int f = s & 1; Step st = {s * 77u + 5u, (s % 2) ? 0u : 400u, count, 0}; [q setBytes:&st length:sizeof st atIndex:2];
          if (c == 2) { [q useResource:b[f] usage:MTLResourceUsageRead]; [q useResource:b[1 - f] usage:MTLResourceUsageWrite]; }
          if (c == 0 || c == 8) { [q setComputePipelineState:direct]; [q setBuffer:b[f] offset:0 atIndex:0]; [q setBuffer:b[1 - f] offset:0 atIndex:1]; }
          else if (c == 3) { uint64_t p[2] = {b[f].gpuAddress, b[1 - f].gpuAddress}; [q setComputePipelineState:table]; [q setBytes:p length:16 atIndex:0]; }
          else if (c == 4 || c == 5) { const bool through = (c == 4) != (f == 1); [q setComputePipelineState:through ? toTable : fromTable]; [q setBuffer:t[f] offset:0 atIndex:0]; [q setBuffer:through ? b[f] : b[1 - f] offset:0 atIndex:1]; }
          else { [q setComputePipelineState:c == 7 ? texTable : table]; [q setBuffer:t[f] offset:0 atIndex:0]; }
          if (c == 9) [q dispatchThreadgroupsWithIndirectBuffer:ind indirectBufferOffset:0 threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; else [q dispatchThreadgroups:MTLSizeMake(count / 64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
          if (c == 8 || wait == 1) [q memoryBarrierWithScope:MTLBarrierScopeBuffers]; else if (wait == 2) [q memoryBarrierWithScope:MTLBarrierScopeBuffers | MTLBarrierScopeTextures];
        }
        [q endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted) { ++failed; continue; }
        if (c == 7) [x[steps & 1] getBytes:b[steps & 1].contents bytesPerRow:1024 fromRegion:MTLRegionMake2D(0, 0, 256, 256) mipmapLevel:0];
        const uint32_t *got = (const uint32_t *)b[steps & 1].contents; for (uint32_t i = 0; i < count; ++i) wrong += got[i] != want[i];
      }
      printf("%-48s %s: %llu of %u numbers wrong%s\n", names[c], wrong || failed ? "WRONG" : "right", wrong, count * rounds, failed ? ", a run failed" : ""); bad += wrong || failed;
    }
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"shape"]; d.fragmentFunction = [lib newFunctionWithName:@"over"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Uint;
    id<MTLRenderPipelineState> over = [dev newRenderPipelineStateWithDescriptor:d error:&e]; if (!over) { printf("shapes: %s\n", e.description.UTF8String); return 2; }
    const int sizes[][2] = {{64, 64}, {512, 512}, {3040, 1904}};
    for (auto &z : sizes) for (int kind = 0; kind < 3; ++kind) { uint64_t wrong = 0; const int w = z[0], h = z[1];
      const uint32_t tris = kind == 1 ? 1 : 64, inst = kind == 0 ? 1 : kind == 1 ? 40 : 3;
      uint32_t p[4] = {1, 2, 3, 4}; for (uint32_t n = 0; n < inst; ++n) for (uint32_t t = 0; t < tris; ++t) { const uint32_t k = (t + n * 64u) % 7u + 1u; for (int i = 0; i < 4; ++i) p[i] = (p[i] * 5u + k + i) & 0xFFFFu; }
      for (int r = 0; r < rounds; ++r) @autoreleasepool {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Uint width:w height:h mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
        id<MTLTexture> x = [dev newTextureWithDescriptor:td]; id<MTLBuffer> out = [dev newBufferWithLength:(NSUInteger)w * h * 8 options:MTLResourceStorageModeShared];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = x; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; rp.colorAttachments[0].clearColor = MTLClearColorMake(1, 2, 3, 4);
        id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> q = [cb renderCommandEncoderWithDescriptor:rp]; [q setRenderPipelineState:over];
        [q drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:tris * 3 instanceCount:inst]; [q endEncoding];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:out destinationOffset:0 destinationBytesPerRow:w * 8 destinationBytesPerImage:(NSUInteger)w * h * 8]; [bl endEncoding];
        [cb commit]; [cb waitUntilCompleted]; const uint16_t *g = (const uint16_t *)out.contents; if (cb.status != MTLCommandBufferStatusCompleted) wrong += (uint64_t)w * h;
        for (int i = 0; i < w * h; ++i) wrong += g[i * 4] != p[0] || g[i * 4 + 1] != p[1] || g[i * 4 + 2] != p[2] || g[i * 4 + 3] != p[3];
      }
      char name[80]; snprintf(name, sizeof name, "%d shapes over each other in one draw, %dx%d", tris * inst, w, h); printf("%-48s %s: %llu of %llu pixels wrong\n", name, wrong ? "WRONG" : "right", wrong, (uint64_t)w * h * rounds); bad += wrong != 0;
    }
    printf("%s: %d of 19 cases wrong\n", dev.name.UTF8String, bad); return bad != 0;
  }
}
