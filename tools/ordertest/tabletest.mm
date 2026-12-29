// tabletest [ROUNDS=4]: data that a program finds through a table (Metal 3 argument buffers), in every place where it is used. The first test is ordertest.mm:
// the order of steps in one encoder. Here: does the NEXT encoder, copy or picture see what was written through a table, and do pictures, samplers, arrays,
// nested tables and tables made by an MTLArgumentEncoder arrive? Every writer is slow, so that a missing wait shows. Right answers come from the processor.
// clang++ -std=c++17 -fobjc-arc -O2 -arch arm64e -mmacosx-version-min=26.0 -framework Metal -framework Foundation tabletest.mm -o tabletest
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
static uint slow(uint v) { for (uint i = 0; i < 600u; ++i) v = (v ^ (v >> 7)) * 0x9E3779B1u + i; return v; }
#define LATE(i) (slow(i) == 0x12345u && i == 0x54321u ? 1u : 0u)
struct Ptr { device uint *p; };
struct Two { device uint *from; device uint *to; };
struct Tex { texture2d<uint, access::write> t; };
struct Pic { texture2d<float> t; sampler s; float4 tint; device uint *hits; };
struct Many { array<texture2d<float>, 24> t; };
struct Inner { constant uint *numbers; };
struct Outer { constant Inner *inner; device uint *to; };
struct Verts { const device float4 *at; };
kernel void fill(constant Ptr &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.p[i] = i * 5u + 3u + LATE(i); }
kernel void readThenFill(constant Ptr &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.p[i] = i * 5u + 3u + LATE(i); }
kernel void copy(device const uint *a [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = a[i]; }
kernel void copyT(constant Two &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.to[i] = t.from[i]; }
kernel void paint(constant Tex &t [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { t.t.write(uint4((p.x + p.y * 256u) * 5u + 3u + LATE(p.x + p.y * 256u)), p); }
kernel void nested(constant Outer &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { t.to[i] = t.inner[i & 3u].numbers[i & 255u] + (i & 3u); }
kernel void many(constant Many &t [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = uint(t.t[i % 24u].read(uint2(i & 7u, 0)).x * 255.0f + 0.5f); }
kernel void atomics(constant Ptr &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { atomic_fetch_add_explicit((device atomic_uint *)&t.p[i & 15u], i, memory_order_relaxed); }
struct V { float4 at [[position]]; float2 uv; };
vertex V full(uint v [[vertex_id]]) { V o; float2 c = float2(float(v == 1u) * 4.0f - 1.0f, float(v == 2u) * 4.0f - 1.0f); o.at = float4(c, 0, 1); o.uv = c * float2(0.5f, -0.5f) + 0.5f; return o; }
vertex V fromTable(uint v [[vertex_id]], constant Verts &t [[buffer(0)]]) { V o; o.at = t.at[v]; o.uv = o.at.xy * float2(0.5f, -0.5f) + 0.5f; return o; }
vertex V fromBound(uint v [[vertex_id]], const device float4 *at [[buffer(0)]]) { V o; o.at = at[v]; o.uv = o.at.xy * float2(0.5f, -0.5f) + 0.5f; return o; }
kernel void corners(constant Ptr &t [[buffer(0)]], uint i [[thread_position_in_grid]]) { uint w = LATE(i); if (i < 65533u) return; uint v = i - 65533u;
  device float4 *o = (device float4 *)t.p; o[v] = float4(float(v == 1u) * 4.0f - 1.0f + float(w), float(v == 2u) * 4.0f - 1.0f, 0, 1); }
fragment uint4 readInt(V in [[stage_in]], texture2d<uint> t [[texture(0)]]) { return t.read(uint2(in.at.xy)); }
fragment float4 pic(V in [[stage_in]], constant Pic &t [[buffer(0)]]) { return t.t.sample(t.s, in.uv) * t.tint; }
fragment float4 one(V in [[stage_in]]) { return float4(float(uint(in.at.x) & 255u), float(uint(in.at.y) & 255u), 51.0f, 255.0f) / 255.0f; }
fragment float4 writes(V in [[stage_in]], constant Pic &t [[buffer(0)]]) { uint i = uint(in.at.x) + uint(in.at.y) * 256u; t.hits[i] = i * 5u + 3u + LATE(i); return float4(1); }
)";
int main(int argc, char **argv) {
  @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 4; const uint32_t N = 65536; int bad = 0, cases = 0;
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> Q = [dev newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("%s\n", e.description.UTF8String); return 2; }
    auto fn = [&](NSString *n) { return [lib newFunctionWithName:n]; };
    auto cs = [&](NSString *n) { NSError *x = nil; auto p = [dev newComputePipelineStateWithFunction:fn(n) error:&x]; if (!p) printf("%s: %s\n", n.UTF8String, x.description.UTF8String); return p; };
    auto rs = [&](NSString *v, NSString *f, MTLPixelFormat m) { NSError *x = nil; MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = fn(v); d.fragmentFunction = fn(f); d.colorAttachments[0].pixelFormat = m;
      auto p = [dev newRenderPipelineStateWithDescriptor:d error:&x]; if (!p) printf("%s: %s\n", f.UTF8String, x.description.UTF8String); return p; };
    auto buf = [&](size_t n) { id<MTLBuffer> b = [dev newBufferWithLength:n options:MTLResourceStorageModeShared]; memset(b.contents, 0xAB, n); return b; };
    auto tex = [&](int w, int h, MTLPixelFormat f, bool shared) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
      d.storageMode = shared ? MTLStorageModeShared : MTLStorageModePrivate; return [dev newTextureWithDescriptor:d]; };
    auto table = [&](std::initializer_list<uint64_t> v) { id<MTLBuffer> t = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared]; int i = 0; for (uint64_t x : v) ((uint64_t *)t.contents)[i++] = x; return t; };
    auto run = [&](id<MTLComputeCommandEncoder> q, NSString *n) { [q setComputePipelineState:cs(n)]; [q dispatchThreadgroups:MTLSizeMake(N / 64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; };
    auto pass = [&](id<MTLCommandBuffer> c, id<MTLTexture> t) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore; return [c renderCommandEncoderWithDescriptor:p]; };
    auto toBuffer = [&](id<MTLCommandBuffer> c, id<MTLTexture> t, id<MTLBuffer> o) { id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, 1)
      toBuffer:o destinationOffset:0 destinationBytesPerRow:t.width * 4 destinationBytesPerImage:t.width * t.height * 4]; [b endEncoding]; };
    const MTLResourceUsage R = MTLResourceUsageRead, W = MTLResourceUsageRead | MTLResourceUsageWrite; const MTLRenderStages VS = MTLRenderStageVertex, FS = MTLRenderStageFragment;
    auto linear = [](uint32_t i) { return i * 5u + 3u; };
    auto test = [&](const char *name, std::function<id<MTLBuffer>(id<MTLCommandBuffer>)> body, std::function<uint32_t(uint32_t)> want, uint32_t n) { uint64_t wrong = 0; uint32_t first = 0, got = 0; ++cases; NSString *err = nil;
      for (int r = 0; r < rounds; ++r) @autoreleasepool { id<MTLCommandBuffer> c = [Q commandBuffer]; id<MTLBuffer> o = body(c); [c commit]; [c waitUntilCompleted]; if (c.status != MTLCommandBufferStatusCompleted) { err = c.error.localizedDescription ?: @"failed"; wrong += n; continue; }
        const uint32_t *g = (const uint32_t *)o.contents; for (uint32_t i = 0; i < n; ++i) if (g[i] != want(i)) { if (!wrong++) { first = i; got = g[i]; } } }
      printf("%-66s %s", name, wrong ? "WRONG" : "right"); if (wrong) printf(": %llu of %u, first %u: %#x instead of %#x %s", wrong, n * rounds, first, got, want(first), err ? err.UTF8String : ""); printf("\n"); bad += wrong != 0; };
    auto cOne = [&](id<MTLCommandBuffer> c, NSString *n, id<MTLBuffer> t, std::vector<std::pair<id<MTLResource>, MTLResourceUsage>> use, id<MTLBuffer> second = nil) { id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; for (auto &u : use) [q useResource:u.first usage:u.second];
      [q setBuffer:t offset:0 atIndex:0]; if (second) [q setBuffer:second offset:0 atIndex:1]; run(q, n); [q endEncoding]; };
    test("written through a table, next encoder reads it bound", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); cOne(c, @"fill", table({a.gpuAddress}), {{a, W}}); cOne(c, @"copy", a, {}, o); return o; }, linear, N);
    test("declared, first read bound, then written through a table; next encoder", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4), x = buf(N * 4); id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q useResource:a usage:W];
      [q setBuffer:a offset:0 atIndex:0]; [q setBuffer:x offset:0 atIndex:1]; run(q, @"copy"); [q setBuffer:table({a.gpuAddress}) offset:0 atIndex:0]; run(q, @"readThenFill"); [q endEncoding]; cOne(c, @"copy", a, {}, o); return o; }, linear, N);
    test("written through a table, next encoder reads through a table", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); cOne(c, @"fill", table({a.gpuAddress}), {{a, W}}); cOne(c, @"copyT", table({a.gpuAddress, o.gpuAddress}), {{a, R}, {o, W}}); return o; }, linear, N);
    test("written through a table, then copied by a blit", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); cOne(c, @"fill", table({a.gpuAddress}), {{a, W}}); id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromBuffer:a sourceOffset:0 toBuffer:o destinationOffset:0 size:N * 4]; [b endEncoding]; return o; }, linear, N);
    test("filled by a blit, then read through a table", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b fillBuffer:a range:NSMakeRange(0, N * 4) value:7]; [b endEncoding]; cOne(c, @"copyT", table({a.gpuAddress, o.gpuAddress}), {{a, R}, {o, W}}); return o; }, [](uint32_t) { return 0x07070707u; }, N);
    test("written in one command buffer, read through a table in the next", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); id<MTLCommandBuffer> f = [Q commandBuffer]; cOne(f, @"fill", table({a.gpuAddress}), {{a, W}}); [f commit]; cOne(c, @"copyT", table({a.gpuAddress, o.gpuAddress}), {{a, R}, {o, W}}); return o; }, linear, N);
    test("picture written through a table, then drawn", [&](id<MTLCommandBuffer> c) { auto t = tex(256, 256, MTLPixelFormatR32Uint, false), s = tex(256, 256, MTLPixelFormatR32Uint, false); auto o = buf(N * 4), tb = buf(256); *(MTLResourceID *)tb.contents = t.gpuResourceID;
      id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q useResource:t usage:MTLResourceUsageWrite]; [q setBuffer:tb offset:0 atIndex:0]; [q setComputePipelineState:cs(@"paint")]; [q dispatchThreadgroups:MTLSizeMake(32, 32, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [q endEncoding];
      id<MTLRenderCommandEncoder> d = pass(c, s); [d setRenderPipelineState:rs(@"full", @"readInt", MTLPixelFormatR32Uint)]; [d setFragmentTexture:t atIndex:0]; [d drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [d endEncoding]; toBuffer(c, s, o); return o; }, linear, N);
    for (int bound = 0; bound < 2; ++bound) test(bound ? "corners written through a table, drawn from the bound buffer" : "corners written through a table, drawn through a table", [&](id<MTLCommandBuffer> c) { auto a = buf(64), o = buf(N * 4); auto s = tex(256, 256, MTLPixelFormatRGBA8Unorm, false); auto t = table({a.gpuAddress});
      cOne(c, @"corners", t, {{a, W}}); id<MTLRenderCommandEncoder> d = pass(c, s); [d setRenderPipelineState:rs(bound ? @"fromBound" : @"fromTable", @"one", MTLPixelFormatRGBA8Unorm)]; if (!bound) [d useResource:a usage:R stages:VS]; [d setVertexBuffer:bound ? a : t offset:0 atIndex:0];
      [d drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [d endEncoding]; toBuffer(c, s, o); return o; }, [](uint32_t i) { return (i & 255u) | (i >> 8) << 8 | 51u << 16 | 0xFF000000u; }, N);
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.supportArgumentBuffers = YES; id<MTLSamplerState> near = [dev newSamplerStateWithDescriptor:sd];
    for (int how = 0; how < 3; ++how) test(how == 0 ? "picture, sampler and color in a table of a fragment program" : how == 1 ? "the same table, made by an MTLArgumentEncoder" : "the same table, picture drawn just before", [&](id<MTLCommandBuffer> c) { auto o = buf(N * 4), t = buf(256); auto p = tex(256, 256, MTLPixelFormatRGBA8Unorm, how != 2), s = tex(256, 256, MTLPixelFormatRGBA8Unorm, false);
      if (how != 2) { std::vector<uint32_t> px(N); for (uint32_t i = 0; i < N; ++i) px[i] = (i & 255u) | (i >> 8) << 8 | 51u << 16 | 0xFF000000u; [p replaceRegion:MTLRegionMake2D(0, 0, 256, 256) mipmapLevel:0 withBytes:px.data() bytesPerRow:1024]; }
      else { id<MTLRenderCommandEncoder> d = pass(c, p); [d setRenderPipelineState:rs(@"full", @"one", MTLPixelFormatRGBA8Unorm)]; [d drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [d endEncoding]; }
      const float tint[4] = {1, 1, 0, 1}; if (how == 1) { id<MTLArgumentEncoder> a = [fn(@"pic") newArgumentEncoderWithBufferIndex:0]; [a setArgumentBuffer:t offset:0]; [a setTexture:p atIndex:0]; [a setSamplerState:near atIndex:1]; memcpy([a constantDataAtIndex:2], tint, 16); }
      else { *(MTLResourceID *)t.contents = p.gpuResourceID; ((MTLResourceID *)t.contents)[1] = near.gpuResourceID; memcpy((char *)t.contents + 16, tint, 16); }
      id<MTLRenderCommandEncoder> d = pass(c, s); [d setRenderPipelineState:rs(@"full", @"pic", MTLPixelFormatRGBA8Unorm)]; [d useResource:p usage:R stages:FS]; [d setFragmentBuffer:t offset:0 atIndex:0]; [d drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [d endEncoding]; toBuffer(c, s, o); return o; },
      [](uint32_t i) { return (i & 255u) | (i >> 8) << 8 | 0xFF000000u; }, N);
    test("written through a table by a fragment program, then read bound", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4), t = buf(256); auto s = tex(256, 256, MTLPixelFormatRGBA8Unorm, false); ((uint64_t *)t.contents)[4] = a.gpuAddress; id<MTLRenderCommandEncoder> d = pass(c, s); [d setRenderPipelineState:rs(@"full", @"writes", MTLPixelFormatRGBA8Unorm)];
      [d useResource:a usage:W stages:FS]; [d setFragmentBuffer:t offset:0 atIndex:0]; [d drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [d endEncoding]; cOne(c, @"copy", a, {}, o); return o; }, linear, N);
    test("24 pictures in a table, chosen by a calculated number", [&](id<MTLCommandBuffer> c) { auto o = buf(N * 4), t = buf(256); id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; for (int k = 0; k < 24; ++k) { auto p = tex(8, 1, MTLPixelFormatRGBA8Unorm, true); uint32_t px[8]; for (int x = 0; x < 8; ++x) px[x] = uint32_t(k * 8 + x);
        [p replaceRegion:MTLRegionMake2D(0, 0, 8, 1) mipmapLevel:0 withBytes:px bytesPerRow:32]; ((MTLResourceID *)t.contents)[k] = p.gpuResourceID; [q useResource:p usage:R]; } [q setBuffer:t offset:0 atIndex:0]; [q setBuffer:o offset:0 atIndex:1]; run(q, @"many"); [q endEncoding]; return o; }, [](uint32_t i) { return (i % 24u) * 8u + (i & 7u); }, N);
    test("a table that points to other tables", [&](id<MTLCommandBuffer> c) { auto o = buf(N * 4), in = buf(32); id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; for (int k = 0; k < 4; ++k) { auto n = buf(1024); for (int x = 0; x < 256; ++x) ((uint32_t *)n.contents)[x] = uint32_t(k * 1000 + x); ((uint64_t *)in.contents)[k] = n.gpuAddress; [q useResource:n usage:R]; }
      [q useResource:in usage:R]; [q useResource:o usage:W]; [q setBuffer:table({in.gpuAddress, o.gpuAddress}) offset:0 atIndex:0]; run(q, @"nested"); [q endEncoding]; return o; }, [](uint32_t i) { return (i & 3u) * 1000u + (i & 255u) + (i & 3u); }, N);
    test("sums by atomic additions through a table", [&](id<MTLCommandBuffer> c) { auto a = buf(64); memset(a.contents, 0, 64); cOne(c, @"atomics", table({a.gpuAddress}), {{a, W}}); return a; }, [&](uint32_t i) { uint32_t s = 0; for (uint32_t k = i; k < N; k += 16) s += k; return s; }, 16);
    test("nothing declared, a residency set on the command buffer", [&](id<MTLCommandBuffer> c) { auto a = buf(N * 4), o = buf(N * 4); MTLResidencySetDescriptor *d = [MTLResidencySetDescriptor new]; NSError *x = nil; id<MTLResidencySet> s = [dev newResidencySetWithDescriptor:d error:&x]; if (!s) { printf("residency set: %s\n", x.description.UTF8String); return o; }
      [s addAllocation:a]; [s addAllocation:o]; [s commit]; [c useResidencySet:s]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setBuffer:table({a.gpuAddress}) offset:0 atIndex:0]; run(q, @"fill"); [q setBuffer:table({a.gpuAddress, o.gpuAddress}) offset:0 atIndex:0]; run(q, @"copyT"); [q endEncoding]; return o; }, linear, N);
    printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, cases); return bad != 0;
  }
}
