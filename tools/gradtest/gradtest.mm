// tools/gradtest: looking into a texture with a gradient of one's own. The levels of the texture hold their own number, so the result says which one was taken, and the
// right one is known. In compute and in drawing programs, each invocation with a gradient of its own, and in triangles so small that a pixel's neighbours lie outside.
// Then the speed: level(), a gradient that is the same for all, and one that is not.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation gradtest.mm -o gradtest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>

int main() {
    @autoreleasepool {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; const uint32_t T = 256, W = 128;
        id<MTLLibrary> l = [d newLibraryWithSource:@R"(
#include <metal_stdlib>
using namespace metal;
constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler s8(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
// Between 1 and about 60 texels a step, another one for every pixel.
static float2 of(uint2 p) { uint h = (p.x * 73856093u) ^ (p.y * 19349663u); h ^= h >> 13; h *= 1274126177u; h ^= h >> 16; return float2(exp2(float(h & 255) / 255.0 * 5.8), exp2(float(h >> 8 & 255) / 255.0 * 5.8)) / 256; }
kernel void each(texture2d<float> t [[texture(0)]], device float *o [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { float2 g = of(p); o[p.y * 128 + p.x] = t.sample(s, float2(0.3), gradient2d(float2(g.x, 0), float2(0, g.y))).x; }
struct V { float4 p [[position]]; float2 uv; };
vertex V all(uint i [[vertex_id]]) { float2 u = float2(i & 1, i >> 1) * 2; return {float4(u.x * 2 - 1, 1 - u.y * 2, 0, 1), u}; }
// Triangles of three pixels and less all over the picture; their texture coordinates lie in one plane, so the right level is the same everywhere.
vertex V tiny(uint i [[vertex_id]]) { uint n = i / 6, k = i % 6; float2 c = float2(n % 47, n / 47) + float2(k == 1 || k == 2 || k == 4, k == 2 || k == 4 || k == 5); float2 u = c / 47; return {float4(u.x * 2 - 1, 1 - u.y * 2, 0, 1), u}; }
fragment float each_f(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { float2 g = of(uint2(v.p.xy)); return t.sample(s, float2(0.3), gradient2d(float2(g.x, 0), float2(0, g.y))).x; }
fragment float same_f(V v [[stage_in]], texture2d<float> t [[texture(0)]], constant float &k [[buffer(0)]]) { return t.sample(s, v.uv, gradient2d(dfdx(v.uv) * k, dfdy(v.uv) * k)).x; }
fragment float fract_f(V v [[stage_in]], texture2d<float> t [[texture(0)]], constant float &k [[buffer(0)]]) { float2 a = dfdx(v.uv), b = dfdy(v.uv); float r = 0; for (int i = 0; i < 3; ++i) r = t.sample(s, fract(v.uv * 5) + r * 0.001, gradient2d(a * k, b * k)).x; return r; }
struct A { uint kind, n; float k; };
kernel void speed(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant A &a [[buffer(0)]], uint2 p [[thread_position_in_grid]]) { float2 c = float2(p) / 1024; float g = (1 + float((p.x ^ p.y) & 1) * a.k) / 256; float r = 0;
 for (uint i = 0; i < a.n; ++i) { c += 0.01; if (a.kind == 0) r += t.sample(s, c, level(0.5 * a.k)).x; else if (a.kind == 1) r += t.sample(s, c, gradient2d(float2(a.k / 256, 0), float2(0, a.k / 256))).x; else if (a.kind == 2) r += t.sample(s, c, gradient2d(float2(g, 0), float2(0, g))).x; else if (a.kind == 3) r += t.sample(s8, c, gradient2d(float2(a.k * 6 / 256, 0), float2(0, a.k / 256))).x; else r += t.sample(s8, c, gradient2d(float2(g * 6, 0), float2(0, g))).x; } o.write(r, p); }
)" options:nil error:&e]; if (!l) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:T height:T mipmapped:YES]; td.storageMode = MTLStorageModeShared; id<MTLTexture> t = [d newTextureWithDescriptor:td];
        for (NSUInteger m = 0; m < t.mipmapLevelCount; ++m) { const NSUInteger w = T >> m; NSMutableData *b = [NSMutableData dataWithLength:w * w * 4]; float *v = (float *)b.mutableBytes; for (NSUInteger i = 0; i < w * w; ++i) v[i] = m; [t replaceRegion:MTLRegionMake2D(0, 0, w, w) mipmapLevel:m withBytes:v bytesPerRow:w * 4]; }
        auto of = [](uint32_t x, uint32_t y) { uint32_t h = (x * 73856093u) ^ (y * 19349663u); h ^= h >> 13; h *= 1274126177u; h ^= h >> 16; return std::max(float(h & 255), float(h >> 8 & 255)) / 255.0f * 5.8f; };
        int bad = 0; auto say = [&](const char *name, const float *r, float level, bool own) { int wrong = 0, seen = 0; float most = 0; for (uint32_t y = 0; y < W; ++y) for (uint32_t x = 0; x < W; ++x) { const float want = own ? of(x, y) : level, off = fabsf(r[y * W + x] - want); ++seen; wrong += off > 0.06f; most = std::max(most, off); } bad += wrong != 0; printf("%-58s %5d of %d wrong, most %.3f levels off\n", name, wrong, seen, most); };
        id<MTLBuffer> o = [d newBufferWithLength:W * W * 4 options:0]; id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"each"] error:&e];
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder]; [c setComputePipelineState:p]; [c setTexture:t atIndex:0]; [c setBuffer:o offset:0 atIndex:0]; [c dispatchThreads:MTLSizeMake(W, W, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; say("compute, a gradient for every thread", (float *)o.contents, 0, true);
        struct { const char *name, *v, *f; uint32_t n; float k; bool own; } draws[] = {{"drawing, a gradient for every pixel", "all", "each_f", 3, 0, true}, {"drawing, derivatives times 4", "all", "same_f", 3, 4, false}, {"tiny triangles, a gradient for every pixel", "tiny", "each_f", 47 * 47 * 6, 0, true},
            {"tiny triangles, derivatives times 4", "tiny", "same_f", 47 * 47 * 6, 4, false}, {"tiny triangles, derivatives times 4, three in a row", "tiny", "fract_f", 47 * 47 * 6, 4, false}};
        for (const auto &x : draws) { MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [l newFunctionWithName:@(x.v)]; pd.fragmentFunction = [l newFunctionWithName:@(x.f)]; pd.colorAttachments[0].pixelFormat = MTLPixelFormatR32Float; id<MTLRenderPipelineState> rp = [d newRenderPipelineStateWithDescriptor:pd error:&e];
            MTLTextureDescriptor *cd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:W height:W mipmapped:NO]; cd.usage = MTLTextureUsageRenderTarget; cd.storageMode = MTLStorageModePrivate; id<MTLTexture> pic = [d newTextureWithDescriptor:cd]; MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = pic; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; r.colorAttachments[0].clearColor = MTLClearColorMake(-100, 0, 0, 0);
            cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:r]; [re setRenderPipelineState:rp]; [re setFragmentTexture:t atIndex:0]; [re setFragmentBytes:&x.k length:4 atIndex:0]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:x.n]; [re endEncoding];
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:pic sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, W, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * W * 4]; [b endEncoding]; [cb commit]; [cb waitUntilCompleted]; say(x.name, (float *)o.contents, log2f(float(T) / W * x.k), x.own); }
        id<MTLComputePipelineState> sp = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"speed"] error:&e]; MTLTextureDescriptor *od = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:1024 height:1024 mipmapped:NO]; od.usage = MTLTextureUsageShaderWrite; od.storageMode = MTLStorageModePrivate; id<MTLTexture> out = [d newTextureWithDescriptor:od];
        const char *kinds[] = {"level()", "a gradient, the same for all", "a gradient for every thread", "the same for all, 8 along", "for every thread, 8 along"};
        for (uint32_t k = 0; k < 5; ++k) { double best = 1e9; for (int i = 0; i < 12; ++i) { struct { uint32_t kind, n; float k; } a = {k, 32, 1}; cb = [q commandBuffer]; c = [cb computeCommandEncoder]; [c setComputePipelineState:sp]; [c setTexture:t atIndex:0]; [c setTexture:out atIndex:1]; [c setBytes:&a length:12 atIndex:0]; for (int j = 0; j < 8; ++j) [c dispatchThreads:MTLSizeMake(1024, 1024, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [c endEncoding]; [cb commit]; [cb waitUntilCompleted]; best = std::min(best, cb.GPUEndTime - cb.GPUStartTime); }
            printf("%-40s %6.2f billion lookups a second\n", kinds[k], 1024.0 * 1024 * 32 * 8 / best / 1e9); }
        printf("%s: %d of 6 cases wrong\n", d.name.UTF8String, bad); return bad != 0;
    }
}
