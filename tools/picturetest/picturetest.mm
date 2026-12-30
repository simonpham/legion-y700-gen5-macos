// picturetest [ROUNDS=2 [NAMEPART]]: does everybody see a picture's NEW content? A picture is read (so every cache on the way holds the old content), changed, and read again,
// 24 times in one command buffer, each time with other colors. Who changes it: a compute step, a clear, a clear and a drawing, a drawing alone, a copy. Who reads it: a
// compute step or a drawing, through a sampler or by place. In two formats, four sizes, alone or as slice 1 of an array. Right answers come from the processor.
// clang++ -std=c++20 -fobjc-arc -O2 -arch arm64e -mmacosx-version-min=26.0 -framework Metal -framework Foundation picturetest.mm -o picturetest
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct Step { uint step, side, late, pad; };
static float4 color(uint2 p, uint s) { uint v = (p.x * 7u + p.y * 13u + s * 37u); return float4(float(v & 255u), float((v * 3u) & 255u), float((s * 11u) & 255u), 255.0f) / 255.0f; }
static uint slow(uint v, uint n) { for (uint i = 0; i < n; ++i) v = (v ^ (v >> 7)) * 0x9E3779B1u + i; return v; }
static uint pack(float4 c) { uint4 b = uint4(c * 255.0f + 0.5f); return b.x | b.y << 8 | b.z << 16 | b.w << 24; }
constexpr sampler near(coord::normalized, filter::nearest, address::clamp_to_edge);
kernel void paint(texture2d<float, access::write> t [[texture(0)]], constant Step &s [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { float4 c = color(p, s.step); if (slow(p.x + p.y * s.side, s.late) == 0x12345u) c.x += 0.001f; t.write(c, p); }
// Every 1/16 of a side: 256 places of the picture into the step's part of the list.
static uint2 place(uint i, uint side) { return uint2(i & 15u, i >> 4) * (side / 16u) + side / 32u; }
kernel void readK(texture2d<float, access::read> t [[texture(0)]], constant Step &s [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = pack(t.read(place(i, s.side))); }
kernel void sampleK(texture2d<float> t [[texture(0)]], constant Step &s [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = pack(t.sample(near, (float2(place(i, s.side)) + 0.5f) / float(s.side), level(0))); }
struct V { float4 at [[position]]; };
vertex V full(uint v [[vertex_id]]) { V o; o.at = float4(float(v == 1u) * 4.0f - 1.0f, float(v == 2u) * 4.0f - 1.0f, 0, 1); return o; }
fragment float4 paintF(V in [[stage_in]], constant Step &s [[buffer(0)]]) { return color(uint2(in.at.xy), s.step); }
fragment float4 readF(V in [[stage_in]], texture2d<float> t [[texture(0)]], constant Step &s [[buffer(0)]], device uint *o [[buffer(1)]]) { uint2 q = uint2(in.at.xy); uint i = q.x + q.y * 16u; float4 c = t.sample(near, (float2(place(i, s.side)) + 0.5f) / float(s.side)); o[i] = pack(c); return c; }
)";
static uint32_t want(uint32_t i, uint32_t side, uint32_t s, bool clear) {
  if (clear) return (s * 37u & 255u) | (s * 111u & 255u) << 8 | (s * 11u & 255u) << 16 | 255u << 24;
  const uint32_t x = (i & 15u) * (side / 16u) + side / 32u, y = (i >> 4) * (side / 16u) + side / 32u, v = x * 7u + y * 13u + s * 37u;
  return (v & 255u) | (v * 3u & 255u) << 8 | (s * 11u & 255u) << 16 | 255u << 24; }
int main(int argc, char **argv) {
  @autoreleasepool {
    const int rounds = argc > 1 ? atoi(argv[1]) : 2; const char *part = argc > 2 ? argv[2] : ""; enum { Steps = 24, Places = 256 };
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:@(kSource) options:nil error:&e]; if (!lib) { printf("%s\n", e.description.UTF8String); return 2; }
    auto cs = [&](NSString *n) { NSError *x = nil; auto p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:n] error:&x]; if (!p) { printf("%s\n", x.description.UTF8String); exit(2); } return p; };
    auto rs = [&](NSString *f, MTLPixelFormat m) { NSError *x = nil; MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"full"]; d.fragmentFunction = [lib newFunctionWithName:f]; d.colorAttachments[0].pixelFormat = m;
      auto p = [dev newRenderPipelineStateWithDescriptor:d error:&x]; if (!p) { printf("%s\n", x.description.UTF8String); exit(2); } return p; };
    id<MTLComputePipelineState> paint = cs(@"paint"), readK = cs(@"readK"), sampleK = cs(@"sampleK");
    const MTLPixelFormat formats[] = {MTLPixelFormatRGBA8Unorm, MTLPixelFormatRGBA16Float}; const char *formatNames[] = {"RGBA8", "RGBA16F"};
    id<MTLRenderPipelineState> paintF[2] = {rs(@"paintF", formats[0]), rs(@"paintF", formats[1])}, readF = rs(@"readF", MTLPixelFormatRGBA8Unorm);
    const char *writers[] = {"compute step", "clear", "clear + drawing", "drawing", "copy", "compute step in the reader's encoder"}, *readers[] = {"compute, by place", "compute, sampler", "drawing, sampler"};
    MTLTextureDescriptor *sd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO]; sd.usage = MTLTextureUsageRenderTarget; sd.storageMode = MTLStorageModePrivate; id<MTLTexture> small = [dev newTextureWithDescriptor:sd];
    int bad = 0, cases = 0;
    for (int w = 0; w < 6; ++w) for (int r = 0; r < 3; ++r) { if (w == 5 && r == 2) continue; for (int f = 0; f < 2; ++f) for (uint32_t side : {64u, 256u, 1024u, 2048u}) for (int slice = 0; slice < 2; ++slice) {
      char name[160]; snprintf(name, sizeof name, "%s -> %s, %s %u%s", writers[w], readers[r], formatNames[f], side, slice ? ", slice 1" : ""); if (!strstr(name, part)) continue;
      uint64_t wrong = 0, stale = 0; const char *failed = ""; ++cases; std::string first;
      for (int round = 0; round < rounds; ++round) @autoreleasepool {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[f] width:side height:side mipmapped:NO]; if (slice) d.textureType = MTLTextureType2DArray, d.arrayLength = 2;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModePrivate; id<MTLTexture> whole = [dev newTextureWithDescriptor:d];
        id<MTLTexture> t = slice ? [whole newTextureViewWithPixelFormat:formats[f] textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(1, 1)] : whole;
        const uint32_t bytes = f ? 8 : 4; id<MTLBuffer> out = [dev newBufferWithLength:Steps * Places * 4 options:MTLResourceStorageModeShared], from = nil; memset(out.contents, 0xEE, out.length);
        if (w == 4) { from = [dev newBufferWithLength:size_t(side) * side * bytes * 2 options:MTLResourceStorageModeShared]; }
        id<MTLCommandBuffer> c = [queue commandBuffer];
        // For a copy the source is painted on the GPU first: two pictures' worth, taken by turns, colors of step 0 and 1.
        if (w == 4) for (uint32_t s = 0; s < 2; ++s) { struct { uint32_t step, side, late, pad; } st = {s, side, 0, 0}; id<MTLTexture> tmp = [dev newTextureWithDescriptor:({ MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[f] width:side height:side mipmapped:NO]; x.usage = MTLTextureUsageShaderWrite; x.storageMode = MTLStorageModePrivate; x; })];
          id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setComputePipelineState:paint]; [q setTexture:tmp atIndex:0]; [q setBytes:&st length:16 atIndex:0]; [q dispatchThreadgroups:MTLSizeMake(side / 8, side / 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [q endEncoding];
          id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromTexture:tmp sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(side, side, 1) toBuffer:from destinationOffset:size_t(side) * side * bytes * s destinationBytesPerRow:side * bytes destinationBytesPerImage:size_t(side) * side * bytes]; [b endEncoding]; }
        for (uint32_t s = 0; s < Steps; ++s) {
          struct { uint32_t step, side, late, pad; } st = {w == 4 ? s & 1u : s, side, side <= 256 ? 300u : 20u, 0}; id<MTLComputeCommandEncoder> same = nil;
          if (w == 0 || w == 5) { id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setComputePipelineState:paint]; [q setTexture:t atIndex:0]; [q setBytes:&st length:16 atIndex:0]; [q dispatchThreadgroups:MTLSizeMake(side / 8, side / 8, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; if (w == 5) same = q; else [q endEncoding]; }
          else if (w == 4) { id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromBuffer:from sourceOffset:size_t(side) * side * bytes * (s & 1u) sourceBytesPerRow:side * bytes sourceBytesPerImage:size_t(side) * side * bytes sourceSize:MTLSizeMake(side, side, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)]; [b endEncoding]; }
          else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = t; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].loadAction = w == 3 ? MTLLoadActionDontCare : MTLLoadActionClear;
            p.colorAttachments[0].clearColor = MTLClearColorMake((s * 37u & 255u) / 255.0, (s * 111u & 255u) / 255.0, (s * 11u & 255u) / 255.0, 1); id<MTLRenderCommandEncoder> q = [c renderCommandEncoderWithDescriptor:p];
            if (w != 1) { [q setRenderPipelineState:paintF[f]]; [q setFragmentBytes:&st length:16 atIndex:0]; [q drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [q endEncoding]; }
          if (r < 2) { id<MTLComputeCommandEncoder> q = same ?: [c computeCommandEncoder]; [q setComputePipelineState:r ? sampleK : readK]; [q setTexture:t atIndex:0]; [q setBytes:&st length:16 atIndex:0]; [q setBuffer:out offset:s * Places * 4 atIndex:1]; [q dispatchThreadgroups:MTLSizeMake(Places / 64, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [q endEncoding]; }
          else { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new]; p.colorAttachments[0].texture = small; p.colorAttachments[0].storeAction = MTLStoreActionStore; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; id<MTLRenderCommandEncoder> q = [c renderCommandEncoderWithDescriptor:p];
            [q setRenderPipelineState:readF]; [q setFragmentTexture:t atIndex:0]; [q setFragmentBytes:&st length:16 atIndex:0]; [q setFragmentBuffer:out offset:s * Places * 4 atIndex:1]; [q drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [q endEncoding]; }
        }
        [c commit]; [c waitUntilCompleted]; if (c.status != MTLCommandBufferStatusCompleted) { failed = ", a run failed"; wrong += Places; continue; }
        const uint32_t *got = (const uint32_t *)out.contents;
        for (uint32_t s = 0; s < Steps; ++s) for (uint32_t i = 0; i < Places; ++i) { const uint32_t k = w == 4 ? s & 1u : s, g = got[s * Places + i]; if (g == want(i, side, k, w == 1)) continue;
          ++wrong; stale += s && g == want(i, side, k - 1u, w == 1); if (first.empty()) { char x[90]; snprintf(x, sizeof x, " first: step %u place %u is %08x instead of %08x", s, i, g, want(i, side, k, w == 1)); first = x; } }
      }
      if (wrong) printf("%-70s WRONG: %llu of %d, %llu of them the old content%s%s\n", name, wrong, rounds * Steps * Places, stale, failed, first.c_str()); bad += wrong != 0;
    } }
    printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, cases); return bad != 0;
  }
}
