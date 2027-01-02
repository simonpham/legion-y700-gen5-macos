// tilespots [PART]: what a render pass costs, in 726 kinds: 256, 512 or 1024 a side; 8-bit or half-float colour, blended or not; without depth, with a depth buffer
// that is thrown away or kept, near or far things first, cheap or dear shading; cleared or kept from before; from one dot to sixteen full layers. Best time of
// each in microseconds, 40 ms of rest between them (about 25 s for all). Compare two drivers, or NM_A840_ONE_TILE=0 with 1 (Metal patch 0120), in turns and
// more than once: the chip's clock moves single numbers by up to 1.7 times.
// xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o tilespots tilespots.mm
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <unistd.h>
struct Format { const char *name; MTLPixelFormat colour; bool depth, keep, nearFirst = false, dear = false; };
struct Work { const char *name; int draws, side; };                 // side: of a square in 1/32 of the picture
int main(int argc, char **argv) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; const char *part = argc > 1 ? argv[1] : "";
  NSString *s = @"#include <metal_stdlib>\nusing namespace metal; struct V { float4 at [[position]]; float4 c [[flat]]; };\n"
    "vertex V v(uint i [[vertex_id]], uint n [[instance_id]], constant float &side [[buffer(0)]], constant bool &near [[buffer(1)]]) { float2 o = side >= 1 ? 0 : float2((n * 7) % 13, (n * 5) % 11) / float2(13, 11) * (1 - side); float2 p = float2(i == 1 || i == 2 || i == 4, i == 2 || i == 4 || i == 5) * side + o;"
    " return {float4(p * 2 - 1, near ? 0.1f + n * 0.003f : 0.9f - n * 0.003f, 1), float4(n + 1) * 0.013f}; }\nfragment float4 f(V i [[stage_in]]) { return i.c + 1e-4f * fract(i.at.x * 0.37f); }\nfragment float4 g(V i [[stage_in]]) { float a = i.at.x * 0.01f; for (int n = 0; n < 24; ++n) a = sin(a + i.at.y * 0.001f); return i.c + a * 0.01f; }";
  id<MTLLibrary> l = [d newLibraryWithSource:s options:nil error:&e]; if (!l) { puts(e.localizedDescription.UTF8String); return 1; }
  const Format formats[] = {{"8 bits", MTLPixelFormatRGBA8Unorm, false, false}, {"16 bits, half", MTLPixelFormatRGBA16Float, false, false}, {"8 bits, depth", MTLPixelFormatRGBA8Unorm, true, false}, {"8 bits, depth kept", MTLPixelFormatRGBA8Unorm, true, true},
    {"near: 8 bits, depth", MTLPixelFormatRGBA8Unorm, true, false, true}, {"near: 8 bits, depth, dear", MTLPixelFormatRGBA8Unorm, true, false, true, true}, {"near: 16 bits, half, depth", MTLPixelFormatRGBA16Float, true, false, true}, {"far: 16 bits, half, depth", MTLPixelFormatRGBA16Float, true, false},
    {"far: 8 bits, depth, dear", MTLPixelFormatRGBA8Unorm, true, false, false, true}};
  const Work works[] = {{"1 dot", 1, 1}, {"4 dots", 4, 1}, {"16 dots", 16, 1}, {"64 dots", 64, 1}, {"4 eighths", 4, 4}, {"16 eighths", 16, 4}, {"64 eighths", 64, 4}, {"1 full", 1, 32}, {"2 full", 2, 32}, {"4 full", 4, 32}, {"16 full", 16, 32}};
  for (auto &f : formats) for (int blend : {0, 1}) {
    if (blend && f.depth) continue;
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"v"]; p.fragmentFunction = [l newFunctionWithName:f.dear ? @"g" : @"f"]; auto t = p.colorAttachments[0]; t.pixelFormat = f.colour; if (f.depth) p.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    if (blend) t.blendingEnabled = YES, t.sourceRGBBlendFactor = t.destinationRGBBlendFactor = t.sourceAlphaBlendFactor = t.destinationAlphaBlendFactor = MTLBlendFactorOne;
    id<MTLRenderPipelineState> pso = [d newRenderPipelineStateWithDescriptor:p error:&e]; if (!pso) { puts(e.localizedDescription.UTF8String); return 1; }
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthCompareFunction = MTLCompareFunctionLessEqual; dd.depthWriteEnabled = YES; id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:dd];
    for (int side : {256, 512, 1024}) {
      auto tex = [&](MTLPixelFormat pf) { MTLTextureDescriptor *x = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:side height:side mipmapped:NO]; x.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; x.storageMode = MTLStorageModePrivate; return [d newTextureWithDescriptor:x]; };
      id<MTLTexture> out = tex(f.colour), z = f.depth ? tex(MTLPixelFormatDepth32Float) : nil;
      for (int load : {0, 1}) for (auto &w : works) {
        char name[120]; snprintf(name, sizeof name, "%s%s, %d, %s, %s", f.name, blend ? ", blended" : "", side, load ? "kept" : "cleared", w.name); if (!strstr(name, part)) continue;
        double best = 1e9; const float size = w.side / 32.f;
        for (int r = 0; r < 5; ++r) { id<MTLCommandBuffer> cb = [q commandBuffer];
          for (int k = 0; k < 8; ++k) { MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; auto c = rp.colorAttachments[0]; c.texture = out; c.loadAction = load && (r || k) ? MTLLoadActionLoad : MTLLoadActionClear; c.storeAction = MTLStoreActionStore;
            if (z) rp.depthAttachment.texture = z, rp.depthAttachment.clearDepth = 1, rp.depthAttachment.loadAction = load && f.keep && (r || k) ? MTLLoadActionLoad : MTLLoadActionClear, rp.depthAttachment.storeAction = f.keep ? MTLStoreActionStore : MTLStoreActionDontCare;
            id<MTLRenderCommandEncoder> x = [cb renderCommandEncoderWithDescriptor:rp]; [x setRenderPipelineState:pso]; if (z) [x setDepthStencilState:ds]; [x setVertexBytes:&size length:4 atIndex:0]; [x setVertexBytes:&f.nearFirst length:1 atIndex:1];
            for (int n = 0; n < w.draws; ++n) [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:1 baseInstance:n]; [x endEncoding]; }
          [cb commit]; [cb waitUntilCompleted]; if (r) best = std::min(best, (cb.GPUEndTime - cb.GPUStartTime) * 1e6 / 8); }
        printf("%-56s %8.1f us\n", name, best); fflush(stdout); usleep(40000); } } }
} }
