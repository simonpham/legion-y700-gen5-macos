// edgetest [NAMEPART]: things a Metal program may do and few do, each of which was wrong in some version of the drivers for these chips. Right answers come from the processor.
// clang++ -std=c++20 -fobjc-arc -O2 -arch arm64e -mmacosx-version-min=26.0 -framework Metal -framework Foundation edgetest.mm -o edgetest
#import <Metal/Metal.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <string>
#include <thread>
#include <vector>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct V { float4 at [[position]]; };
vertex V tri(uint v [[vertex_id]], constant float &z [[buffer(0)]]) { V o; o.at = float4(float(v == 1u) * 4.0f - 1.0f, float(v == 2u) * 4.0f - 1.0f, z, 1); return o; }
fragment float4 red(V in [[stage_in]]) { return float4(1, 0, 0, 1); }
struct Four { float4 a [[color(0)]]; float4 b [[color(1)]]; float4 c [[color(2)]]; float4 d [[color(3)]]; };
fragment Four four(V in [[stage_in]]) { return {float4(1, 0, 0, 1), float4(0, 1, 0, 1), float4(0, 0, 1, 1), float4(1, 1, 0, 1)}; }
kernel void count(device uint *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = i * 3u + 1u; }
)";
static const char *kMatrix = R"(
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;
kernel void scale(device const float *a [[buffer(0)]], device float *o [[buffer(1)]], constant float &by [[buffer(2)]]) { simdgroup_float8x8 m; simdgroup_load(m, a, 8); m.thread_elements() = m.thread_elements() * by; simdgroup_store(m, o, 8); }
kernel void halve(device const float *a [[buffer(0)]], device float *o [[buffer(1)]], constant float &by [[buffer(2)]]) { simdgroup_float8x8 m; simdgroup_load(m, a, 8); m.thread_elements() = m.thread_elements() * 0.5f + 3.0f; simdgroup_store(m, o, 8); }
kernel void plus(device const float *a [[buffer(0)]], device float *o [[buffer(1)]], constant float &by [[buffer(2)]]) { simdgroup_float8x8 m, n = simdgroup_float8x8(3.0f); simdgroup_load(m, a, 8); m.thread_elements() = m.thread_elements() + n.thread_elements(); simdgroup_store(m, o, 8); }
kernel void times(device const float *a [[buffer(0)]], device float *o [[buffer(1)]], constant float &by [[buffer(2)]]) { simdgroup_float8x8 m, n = simdgroup_float8x8(by); simdgroup_load(m, a, 8); m = m * n; simdgroup_store(m, o, 8); }
)";
int main(int argc, char **argv) {
  @autoreleasepool {
    const char *part = argc > 1 ? argv[1] : ""; int bad = 0, cases = 0; setvbuf(stdout, nullptr, _IOLBF, 0);
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("%s\n", e.description.UTF8String); return 2; }
    auto test = [&](const std::string &name, std::function<std::string()> body) { if (!strstr(name.c_str(), part)) return; ++cases; std::string said; @autoreleasepool { said = body(); } printf("%-74s %s%s\n", name.c_str(), said.empty() ? "right" : "WRONG: ", said.c_str()); bad += !said.empty(); };
    auto done = [&](id<MTLCommandBuffer> c) -> std::string { [c commit]; [c waitUntilCompleted]; return c.status == MTLCommandBufferStatusCompleted ? "" : std::string("the work failed: ") + (c.error.localizedDescription.UTF8String ?: "?"); };
    auto tex = [&](MTLPixelFormat f, NSUInteger w, NSUInteger h, MTLTextureUsage u) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.usage = u; d.storageMode = MTLStorageModePrivate; return [dev newTextureWithDescriptor:d]; };
    auto read = [&](id<MTLTexture> t, NSUInteger bytes, std::vector<uint8_t> &to) -> std::string { id<MTLBuffer> b = [dev newBufferWithLength:t.width * t.height * bytes options:MTLResourceStorageModeShared]; id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLBlitCommandEncoder> q = [c blitCommandEncoder];
      [q copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:t.width * bytes destinationBytesPerImage:t.width * t.height * bytes]; [q endEncoding];
      const std::string said = done(c); to.assign((uint8_t *)b.contents, (uint8_t *)b.contents + b.length); return said; };

    // A pipeline with colors in a pass that has none of them, or not all: what is missing is left out, everything else arrives. (Behind a gap Apple's own chip puts the colors elsewhere: not looked at.)
    for (NSUInteger side : {64ul, 512ul, 2048ul}) for (uint32_t bound : {0u, 1u, 2u, 5u, 10u, 15u}) for (int colors : {1, 4}) { if (colors == 1 && bound > 1) continue; if (colors == 4 && bound == 0 && side == 64) continue;
      char name[120]; snprintf(name, sizeof name, "pipeline with %d colors and depth, the pass has colors %#x and depth, %lu", colors, bound, side);
      test(name, [&]() -> std::string { MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"tri"]; d.fragmentFunction = [lib newFunctionWithName:colors == 1 ? @"red" : @"four"]; d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        for (int i = 0; i < colors; ++i) d.colorAttachments[i].pixelFormat = MTLPixelFormatRGBA8Unorm; NSError *x = nil; id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&x]; if (!p) return x.localizedDescription.UTF8String;
        MTLDepthStencilDescriptor *s = [MTLDepthStencilDescriptor new]; s.depthCompareFunction = MTLCompareFunctionLess; s.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [dev newDepthStencilStateWithDescriptor:s];
        id<MTLTexture> depth = tex(MTLPixelFormatDepth32Float, side, side, MTLTextureUsageRenderTarget), color[4] = {}; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.depthAttachment.texture = depth; r.depthAttachment.clearDepth = 1; r.depthAttachment.loadAction = MTLLoadActionClear; r.depthAttachment.storeAction = MTLStoreActionStore;
        for (int i = 0; i < colors; ++i) if (bound >> i & 1) { color[i] = tex(MTLPixelFormatRGBA8Unorm, side, side, MTLTextureUsageRenderTarget); r.colorAttachments[i].texture = color[i]; r.colorAttachments[i].loadAction = MTLLoadActionClear; r.colorAttachments[i].storeAction = MTLStoreActionStore; }
        id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLRenderCommandEncoder> q = [c renderCommandEncoderWithDescriptor:r]; [q setRenderPipelineState:p]; [q setDepthStencilState:ds];
        for (float z : {0.75f, 0.5f, 0.25f, 0.6f}) { [q setVertexBytes:&z length:4 atIndex:0]; [q drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [q endEncoding];
        std::string said = done(c); if (!said.empty()) return said; std::vector<uint8_t> got; said = read(depth, 4, got); if (!said.empty()) return said; uint64_t wrong = 0; for (size_t i = 0; i < got.size(); i += 4) { float z; memcpy(&z, &got[i], 4); wrong += z != 0.25f; }
        if (wrong) return std::to_string(wrong) + " depths";
        const uint32_t want[4] = {0xff0000ff, 0xff00ff00, 0xffff0000, 0xff00ffff}; for (int i = 0; i < 4 && color[i]; ++i) { said = read(color[i], 4, got); if (!said.empty()) return said; for (size_t k = 0; k < got.size(); k += 4) { uint32_t v; memcpy(&v, &got[k], 4); wrong += v != want[i]; } if (wrong) return std::to_string(wrong) + " places of color " + std::to_string(i); }
        return ""; }); }

    // Somebody waits for a command buffer that is still being filled: the wait may not hand it in.
    for (int scheduled = 0; scheduled < 2; ++scheduled) test(scheduled ? "waitUntilScheduled before the commit" : "waitUntilCompleted before the commit", [&]() -> std::string {
      id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"count"] error:nil]; id<MTLBuffer> o = [dev newBufferWithLength:4096 options:MTLResourceStorageModeShared]; id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder];
      std::atomic<bool> back{false}; std::thread waiter([&] { if (scheduled) [c waitUntilScheduled]; else [c waitUntilCompleted]; back = true; }); usleep(60000); const bool early = back; [q setComputePipelineState:p]; [q setBuffer:o offset:0 atIndex:0]; [q dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [q endEncoding];
      const std::string said = done(c); waiter.join(); if (!said.empty()) return said; if (early) return "the wait was over before the commit"; for (uint32_t i = 0; i < 1024; ++i) if (((uint32_t *)o.contents)[i] != i * 3 + 1) return "the numbers"; return ""; });

    // Copies between pictures that lie in private buffers, of places no block copy fits. Also inside one picture.
    for (int same = 0; same < 2; ++same) for (int bytes : {1, 2, 4}) test(std::string("copy of an odd piece, private pictures in buffers, ") + std::to_string(bytes) + (same ? " bytes, inside one" : " bytes"), [&]() -> std::string {
      const MTLPixelFormat f = bytes == 1 ? MTLPixelFormatR8Unorm : bytes == 2 ? MTLPixelFormatRG8Unorm : MTLPixelFormatRGBA8Unorm; const NSUInteger w = 200, h = 90, row = 1024; MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageShaderRead;
      std::vector<uint8_t> a(row * h), b(row * h); for (size_t i = 0; i < a.size(); ++i) a[i] = uint8_t(i * 7 + i / row * 3), b[i] = uint8_t(i * 5 + 100); if (same) b = a;
      id<MTLBuffer> sa = [dev newBufferWithBytes:a.data() length:a.size() options:MTLResourceStorageModeShared], sb = [dev newBufferWithBytes:b.data() length:b.size() options:MTLResourceStorageModeShared], pa = [dev newBufferWithLength:a.size() options:MTLResourceStorageModePrivate], pb = same ? pa : [dev newBufferWithLength:a.size() options:MTLResourceStorageModePrivate];
      id<MTLTexture> ta = [pa newTextureWithDescriptor:d offset:0 bytesPerRow:row], tb = same ? ta : [pb newTextureWithDescriptor:d offset:0 bytesPerRow:row]; if (!ta || !tb) return "no picture"; id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLBlitCommandEncoder> q = [c blitCommandEncoder];
      [q copyFromBuffer:sa sourceOffset:0 toBuffer:pa destinationOffset:0 size:a.size()]; if (!same) [q copyFromBuffer:sb sourceOffset:0 toBuffer:pb destinationOffset:0 size:a.size()];
      [q copyFromTexture:ta sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(3, 5, 0) sourceSize:MTLSizeMake(37, 21, 1) toTexture:tb destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(same ? 101 : 11, 40, 0)]; [q copyFromBuffer:pb sourceOffset:0 toBuffer:sb destinationOffset:0 size:a.size()]; [q endEncoding];
      const std::string said = done(c); if (!said.empty()) return said; for (NSUInteger y = 0; y < 21; ++y) memcpy(&b[(40 + y) * row + (same ? 101 : 11) * bytes], &a[(5 + y) * row + 3 * bytes], 37 * bytes); const uint8_t *g = (const uint8_t *)sb.contents; size_t wrong = 0; for (NSUInteger y = 0; y < h; ++y) for (NSUInteger x = 0; x < w * bytes; ++x) wrong += g[y * row + x] != b[y * row + x];
      return wrong ? std::to_string(wrong) + " bytes" : ""; });

    // Sums and products with every element of a simdgroup matrix.
    id<MTLLibrary> ml = [dev newLibraryWithSource:@(kMatrix) options:nil error:&e]; if (!ml) printf("simdgroup matrices: %s\n", e.localizedDescription.UTF8String);
    for (NSString *n in ml ? @[@"scale", @"halve", @"plus", @"times"] : @[]) test(std::string("simdgroup matrix, ") + n.UTF8String, [&]() -> std::string { NSError *x = nil; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[ml newFunctionWithName:n] error:&x]; if (!p) return x.localizedDescription.UTF8String;
      id<MTLBuffer> a = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared], o = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared]; for (int i = 0; i < 64; ++i) ((float *)a.contents)[i] = float(i) - 20; const float by = 1.5f; id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder];
      [q setComputePipelineState:p]; [q setBuffer:a offset:0 atIndex:0]; [q setBuffer:o offset:0 atIndex:1]; [q setBytes:&by length:4 atIndex:2]; [q dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(p.threadExecutionWidth, 1, 1)]; [q endEncoding]; const std::string said = done(c); if (!said.empty()) return said;
      int wrong = 0; std::string first; for (int i = 0; i < 64; ++i) { const float v = float(i) - 20, w = [n isEqual:@"halve"] ? v * 0.5f + 3 : [n isEqual:@"plus"] ? v + (i % 9 ? 0.0f : 3.0f) : v * by, g = ((float *)o.contents)[i]; if (std::fabs(g - w) > 1e-4f) { if (!wrong++) first = std::to_string(g) + " instead of " + std::to_string(w); } } return wrong ? std::to_string(wrong) + " of 64, first " + first : ""; });
    printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, cases); return bad != 0;
  }
}
