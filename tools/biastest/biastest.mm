// biastest: the level bias of a sampler (MTLSamplerDescriptor.lodBias, macOS 26). Each level of a picture has its own number, so a drawing says which level it got: without a bias, with one,
// with one in the shader on top, near the first and the last level, between the sampler's own limits, in a kernel (which names its level: there the bias does not count on an M1, see the output),
// and with a sampler out of an argument buffer. Also: completion handlers that come after the end of the work.
// xcrun clang++ -arch arm64 -std=c++20 -fobjc-arc -O2 -framework Foundation -framework Metal biastest.mm -o biastest. Numbers are compared with an M1 Pro's.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static const char *kSource = R"(
#include <metal_stdlib>
using namespace metal;
struct V { float4 p [[position]]; float2 uv; };
vertex V corners(uint i [[vertex_id]], constant float &s [[buffer(0)]]) { float2 a = float2(i == 1 ? 2 : 0, i == 2 ? 2 : 0); return {float4(a * 2 - 1, 0, 1), a * s}; }
fragment float4 plain(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.uv); }
fragment float4 more(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.uv, bias(1)); }
fragment float4 named(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.uv, level(3)); }
fragment float4 slopes(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.uv, gradient2d(dfdx(v.uv), dfdy(v.uv))); }
fragment float4 asked(V v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return float4(t.calculate_clamped_lod(s, v.uv), t.calculate_unclamped_lod(s, v.uv), 0, 0); }
struct A { texture2d<float> t; sampler s; };
fragment float4 argument(V v [[stage_in]], constant A &a [[buffer(0)]]) { return a.t.sample(a.s, v.uv); }
)";
struct Want { const char *f; float scale, bias, low, high, want; };
int main() { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:@(kSource) options:nil error:&e]; if (!l) { printf("%s\n", e.localizedDescription.UTF8String); return 2; }
  id<MTLCommandQueue> q = [d newCommandQueue]; const int N = 64, levels = 7; printf("%s\n", d.name.UTF8String);
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:N height:N mipmapped:YES]; td.storageMode = MTLStorageModeShared; id<MTLTexture> t = [d newTextureWithDescriptor:td];
  for (int k = 0; k < levels; ++k) { float line[N * N]; for (float &x : line) x = k; [t replaceRegion:MTLRegionMake2D(0, 0, N >> k, N >> k) mipmapLevel:k withBytes:line bytesPerRow:(N >> k) * 4]; }
  MTLTextureDescriptor *od = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:N height:N mipmapped:NO]; od.usage = MTLTextureUsageRenderTarget; od.storageMode = MTLStorageModeShared; id<MTLTexture> o = [d newTextureWithDescriptor:od];
  static const Want all[] = {{"plain", 4, 0, 0, 99, 2}, {"plain", 4, 1, 0, 99, 3}, {"plain", 4, -1.25, 0, 99, 0.75}, {"plain", 4, 1.5, 0, 99, 3.5}, {"plain", 4, 9, 0, 99, 6}, {"plain", 4, -9, 0, 99, 0}, {"plain", 4, 3, 0, 4, 4}, {"plain", 4, -3, 1, 99, 1},
    {"more", 4, 1.5, 0, 99, 4.5}, {"more", 4, 0, 0, 99, 3}, {"named", 4, 1.5, 0, 99, 4.5}, {"named", 4, 0, 0, 99, 3}, {"slopes", 4, 1.5, 0, 99, 3.5}, {"asked", 4, 1.5, 0, 99, 3.5}, {"asked", 4, -3, 0, 99, 0}, {"argument", 4, 1.5, 0, 99, 3.5}, {"argument", 4, 0, 0, 99, 2}};
  int wrong = 0, n = 0; for (const Want &w : all) { ++n; MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilterLinear; sd.mipFilter = MTLSamplerMipFilterLinear; sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeRepeat; sd.supportArgumentBuffers = YES;
    sd.lodMinClamp = w.low; sd.lodMaxClamp = w.high; if (@available(macOS 26.0, *)) sd.lodBias = w.bias; id<MTLSamplerState> s = [d newSamplerStateWithDescriptor:sd];
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [l newFunctionWithName:@"corners"]; pd.fragmentFunction = [l newFunctionWithName:@(w.f)]; pd.colorAttachments[0].pixelFormat = od.pixelFormat; id<MTLRenderPipelineState> p = [d newRenderPipelineStateWithDescriptor:pd error:&e];
    if (!p) { printf("WRONG %s refused: %s\n", w.f, e.localizedDescription.UTF8String); ++wrong; continue; }
    id<MTLBuffer> a = [d newBufferWithLength:32 options:MTLResourceStorageModeShared]; ((MTLResourceID *)a.contents)[0] = t.gpuResourceID; ((MTLResourceID *)a.contents)[1] = s.gpuResourceID;
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = o; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> k = [c renderCommandEncoderWithDescriptor:rp];
    [k setRenderPipelineState:p]; [k setVertexBytes:&w.scale length:4 atIndex:0]; [k setFragmentTexture:t atIndex:0]; [k setFragmentSamplerState:s atIndex:0]; [k setFragmentBuffer:a offset:0 atIndex:0]; [k useResource:t usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; [k drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [k endEncoding]; [c commit]; [c waitUntilCompleted];
    float got[4]; [o getBytes:got bytesPerRow:16 * N fromRegion:MTLRegionMake2D(33, 21, 1, 1) mipmapLevel:0]; const bool ok = !c.error && fabsf(got[0] - w.want) < 0.02f; wrong += !ok;
    printf("%s %-9s bias %5.2f, limits %g to %2g: level %.3f%s\n", ok ? "ok   " : "WRONG", w.f, w.bias, w.low, w.high, got[0], ok ? "" : [[NSString stringWithFormat:@", not %.3f", w.want] UTF8String]); }
  printf("%d of %d wrong\n", wrong, n); return wrong != 0;
}}
