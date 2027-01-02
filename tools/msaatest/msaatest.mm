// msaatest: does a picture with several samples per pixel become the right average?
// Every case paints some of the samples of each pixel white, then makes one pixel of them in four ways, and says what came out.
//   stored:   the pass that painted them resolves them at its end
//   later:    a second pass loads them, draws nothing and resolves them (OpenGL's glBlitFramebuffer)
//   shader:   a shader reads every sample and averages them itself (this one shows what is really in the texture)
//   edge:     a slanted triangle: the pixels on its edge have to be grey
// Then a scene of 300 triangles that cut through each other, with a depth for every sample, in three sizes. It is drawn once in the
// plain way (every sample kept, averaged by a shader) and again in the ways games draw it; the picture has to be the same:
//   resolved     the pass resolves what it keeps
//   memoryless   neither colours nor depths are kept, only the resolved picture
//   in two       half of the triangles, then a second pass that loads colours and depths and draws the rest
//   copied       the samples copied into another texture, averaged there
//   two targets  the same picture into two textures at once, the second one resolved
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdio>
#include <vector>
static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
struct Out { float4 at [[position]]; };
vertex Out whole(uint i [[vertex_id]]) { float2 p[3] = {{-1, -1}, {3, -1}, {-1, 3}}; return {float4(p[i], 0.5, 1)}; }
vertex Out slant(uint i [[vertex_id]]) { float2 p[3] = {{-1, -1}, {0.9, -1}, {-1, 0.7}}; return {float4(p[i], 0.5, 1)}; }
struct Paint { float4 c [[color(0)]]; uint mask [[sample_mask]]; };
fragment Paint some(constant uint &mask [[buffer(0)]]) { return {float4(1), mask}; }
fragment float4 white() { return float4(1); }
kernel void average(texture2d_ms<float> from [[texture(0)]], device float *to [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float sum = 0; const uint n = from.get_num_samples();
    for (uint s = 0; s < n; ++s) sum += from.read(at, s).x;
    to[at.y * from.get_width() + at.x] = sum / n;
}
static float next(thread uint &h) { h ^= h << 13; h ^= h >> 17; h ^= h << 5; return float(h & 0xffff) / 65535; }
struct Tri { float4 at [[position]]; float4 c [[flat]]; };
vertex Tri scene(uint i [[vertex_id]], constant uint &w [[buffer(0)]]) {
    uint h = i / 3 * 2654435761u;
    float2 mid; mid.x = next(h) * 2 - 1; mid.y = next(h) * 2 - 1; float4 c = 1; c.x = next(h); c.y = next(h); c.z = next(h); float2 p[3]; float z[3];
    for (int k = 0; k < 3; ++k) { p[k] = mid; p[k].x += (next(h) - 0.5) * 1.1; p[k].y += (next(h) - 0.5) * 1.1; z[k] = 0.1 + 0.8 * next(h); }
    return {float4(p[i % 3], z[i % 3], 1), c};
}
fragment float4 flat1(Tri in [[stage_in]]) { return in.c; }
struct Two { float4 a [[color(0)]]; float4 b [[color(1)]]; };
fragment Two flat2(Tri in [[stage_in]]) { return {float4(0, 1, 0, 1), in.c}; }
kernel void average4(texture2d_ms<float> from [[texture(0)]], device float4 *to [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float4 sum = 0; const uint n = from.get_num_samples();
    for (uint s = 0; s < n; ++s) sum += from.read(at, s);
    to[at.y * from.get_width() + at.x] = sum / n;
}
kernel void take4(texture2d<float> from [[texture(0)]], device float4 *to [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    to[at.y * from.get_width() + at.x] = from.read(at);
}
kernel void take(texture2d<float> from [[texture(0)]], device float *to [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    to[at.y * from.get_width() + at.x] = from.read(at).x;
}
)";
int main() { @autoreleasepool {
    const NSUInteger W = 64, H = 48;
    id<MTLDevice> d = nil;
    for (id<MTLDevice> each in MTLCopyAllDevices()) if (!d || [each.name isEqual:@"Apple M3"]) d = each;
    NSError *e = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:kSource options:nil error:&e];
    if (!lib) { printf("no library: %s\n", e.description.UTF8String); return 2; }
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLComputePipelineState> average = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"average"] error:&e],
        take = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"take"] error:&e];
    id<MTLBuffer> out = [d newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared];
    int wrong = 0, all = 0;
    struct Format { MTLPixelFormat f; const char *name; } formats[] = {{MTLPixelFormatRGBA8Unorm, "rgba8"}, {MTLPixelFormatBGRA8Unorm, "bgra8"},
        {MTLPixelFormatRGBA16Float, "rgba16f"}, {MTLPixelFormatRGB10A2Unorm, "rgb10a2"}, {MTLPixelFormatR8Unorm, "r8"}, {MTLPixelFormatRG11B10Float, "rg11b10f"},
        {MTLPixelFormatR32Float, "r32f"},
        // averaged as light, not as the bytes that hold it: half of white is 0.5, where the average of the bytes is 0.21 (2 January 2027, after NativeMetal 6644657)
        {MTLPixelFormatRGBA8Unorm_sRGB, "rgba8srgb"}, {MTLPixelFormatBGRA8Unorm_sRGB, "bgra8srgb"}, {MTLPixelFormatBGR10_XR_sRGB, "bgr10xrsrgb"}, {MTLPixelFormatBGR10_XR, "bgr10xr"}};
    const auto pipeline = [&](MTLPixelFormat f, NSUInteger n, NSString *v, NSString *p) {
        MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
        r.vertexFunction = [lib newFunctionWithName:v]; r.fragmentFunction = [lib newFunctionWithName:p];
        r.colorAttachments[0].pixelFormat = f; r.rasterSampleCount = n;
        return [d newRenderPipelineStateWithDescriptor:r error:nil];
    };
    for (const Format &f : formats) for (NSUInteger n = 2; n <= 4; n += 2) {
        if (![d supportsTextureSampleCount:n]) continue;
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f.f width:W height:H mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate;
        id<MTLTexture> one = [d newTextureWithDescriptor:t];
        t.textureType = MTLTextureType2DMultisample; t.sampleCount = n;
        id<MTLTexture> many = [d newTextureWithDescriptor:t];
        id<MTLRenderPipelineState> some = pipeline(f.f, n, @"whole", @"some"), slant = pipeline(f.f, n, @"slant", @"white");
        const char *const ways[] = {"stored", "later", "shader"};
        for (int way = 0; way < 3; ++way) for (uint32_t mask = 0; mask <= (1u << n); ++mask) {
            const bool edge = mask == 1u << n;     // the last one: the slanted triangle
            id<MTLCommandBuffer> c = [q commandBuffer];
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
            p.colorAttachments[0].texture = many; p.colorAttachments[0].loadAction = MTLLoadActionClear;
            p.colorAttachments[0].storeAction = way == 0 ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionStore;
            if (way == 0) p.colorAttachments[0].resolveTexture = one;
            id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:p];
            [r setRenderPipelineState:edge ? slant : some];
            [r setFragmentBytes:&mask length:4 atIndex:0];
            [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [r endEncoding];
            if (way == 1) {
                p = [MTLRenderPassDescriptor new];
                p.colorAttachments[0].texture = many; p.colorAttachments[0].loadAction = MTLLoadActionLoad;
                p.colorAttachments[0].resolveTexture = one; p.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve;
                [[c renderCommandEncoderWithDescriptor:p] endEncoding];
            }
            id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
            [k setComputePipelineState:way == 2 ? average : take];
            [k setTexture:way == 2 ? many : one atIndex:0]; [k setBuffer:out offset:0 atIndex:0];
            [k dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
            [k endEncoding]; [c commit]; [c waitUntilCompleted];
            const float *v = (const float *)out.contents;
            ++all;
            if (edge) {
                int grey = 0, full = 0; for (NSUInteger i = 0; i < W * H; ++i) { grey += v[i] > 0.01f && v[i] < 0.99f; full += v[i] >= 0.99f; }
                const bool bad = grey < 4 || full < 900;   // this edge crosses few pixels: 7 of them are grey with 2 samples on an M1
                wrong += bad;
                if (bad) printf("%-9s %lu samples, %-6s the slanted edge: %d grey pixels, %d white\n", f.name, n, ways[way], grey, full);
                continue;
            }
            const float want = float(__builtin_popcount(mask)) / n;
            float worst = v[0]; for (NSUInteger i = 0; i < W * H; ++i) if (std::fabs(v[i] - want) > std::fabs(worst - want)) worst = v[i];
            const bool bad = !(std::fabs(worst - want) <= 0.02f);
            wrong += bad;
            if (bad) printf("%-9s %lu samples, %-6s mask %x: %.3f, not %.3f\n", f.name, n, ways[way], mask, worst, want);
        }
    }
    struct Size { NSUInteger w, h; } sizes[] = {{200, 150}, {1500, 1000}, {3000, 1900}};
    struct Depth { MTLPixelFormat f; const char *name; bool stencil; } depths[] = {{MTLPixelFormatDepth32Float, "depth32f", false}, {MTLPixelFormatDepth16Unorm, "depth16", false},
        {MTLPixelFormatDepth32Float_Stencil8, "depth32f+stencil", true}};
    id<MTLComputePipelineState> average4 = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"average4"] error:&e],
        take4 = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"take4"] error:&e];
    MTLDepthStencilDescriptor *nearer = [MTLDepthStencilDescriptor new];
    nearer.depthCompareFunction = MTLCompareFunctionLess; nearer.depthWriteEnabled = YES;
    id<MTLDepthStencilState> less = [d newDepthStencilStateWithDescriptor:nearer];
    for (const Size &z : sizes) for (int fi = 1; fi < 3; ++fi) for (const Depth &df : depths) for (NSUInteger n = 2; n <= 4; n += 2) @autoreleasepool {
        if (z.w > 2000 && (n == 2 || df.f == MTLPixelFormatDepth16Unorm)) continue;     // the largest: only what games use
        const Format &f = formats[fi];
        const auto texture = [&](MTLPixelFormat pf, NSUInteger samples, bool kept) {
            MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:z.w height:z.h mipmapped:NO];
            t.usage = kept ? MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead : MTLTextureUsageRenderTarget;
            t.storageMode = kept ? MTLStorageModePrivate : MTLStorageModeMemoryless;
            if (samples > 1) { t.textureType = MTLTextureType2DMultisample; t.sampleCount = samples; }
            return [d newTextureWithDescriptor:t];
        };
        const auto pipe = [&](NSString *fragment, int targets) {
            MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
            r.vertexFunction = [lib newFunctionWithName:@"scene"]; r.fragmentFunction = [lib newFunctionWithName:fragment];
            for (int k = 0; k < targets; ++k) r.colorAttachments[k].pixelFormat = f.f;
            r.depthAttachmentPixelFormat = df.f; if (df.stencil) r.stencilAttachmentPixelFormat = df.f;
            r.rasterSampleCount = n;
            return [d newRenderPipelineStateWithDescriptor:r error:nil];
        };
        id<MTLRenderPipelineState> single = pipe(@"flat1", 1), both = pipe(@"flat2", 2);
        id<MTLBuffer> right = nil;
        const char *const ways[] = {"plain", "resolved", "memoryless", "in two", "copied", "two targets"};
        for (int way = 0; way < 6; ++way) {
            const bool kept = way != 2;
            id<MTLTexture> many = texture(f.f, n, kept), first = way == 5 ? texture(f.f, n, true) : nil, deep = texture(df.f, n, kept), one = texture(f.f, 1, true), again = texture(f.f, n, true);
            id<MTLBuffer> to = [d newBufferWithLength:z.w * z.h * 16 options:MTLResourceStorageModeShared];
            id<MTLCommandBuffer> c = [q commandBuffer];
            const bool resolves = way == 1 || way == 2 || way == 3 || way == 5;
            for (int part = 0; part < (way == 3 ? 2 : 1); ++part) {
                MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
                const int at = way == 5; const bool last = way != 3 || part == 1;
                if (at) { p.colorAttachments[0].texture = first; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore; }
                p.colorAttachments[at].texture = many; p.colorAttachments[at].loadAction = part ? MTLLoadActionLoad : MTLLoadActionClear;
                p.colorAttachments[at].clearColor = MTLClearColorMake(0.25, 0.5, 0.75, 1);
                if (resolves && last) p.colorAttachments[at].resolveTexture = one;
                p.colorAttachments[at].storeAction = !(resolves && last) ? MTLStoreActionStore : kept ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionMultisampleResolve;
                p.depthAttachment.texture = deep; p.depthAttachment.loadAction = part ? MTLLoadActionLoad : MTLLoadActionClear; p.depthAttachment.clearDepth = 1;
                p.depthAttachment.storeAction = way == 3 && !part ? MTLStoreActionStore : MTLStoreActionDontCare;
                if (df.stencil) { p.stencilAttachment.texture = deep; p.stencilAttachment.loadAction = part ? MTLLoadActionLoad : MTLLoadActionClear;
                    p.stencilAttachment.storeAction = p.depthAttachment.storeAction; }
                id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:p];
                [r setRenderPipelineState:way == 5 ? both : single]; [r setDepthStencilState:less];
                const uint32_t w = uint32_t(z.w); [r setVertexBytes:&w length:4 atIndex:0];
                for (int k = way == 3 && part ? 15 : 0; k < (way == 3 && !part ? 15 : 30); ++k) [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:k * 30 vertexCount:30];
                [r endEncoding];
            }
            if (way == 4) { id<MTLBlitCommandEncoder> b = [c blitCommandEncoder]; [b copyFromTexture:many toTexture:again]; [b endEncoding]; }
            id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
            [k setComputePipelineState:resolves ? take4 : average4]; [k setTexture:resolves ? one : way == 4 ? again : many atIndex:0]; [k setBuffer:to offset:0 atIndex:0];
            [k dispatchThreads:MTLSizeMake(z.w, z.h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
            [k endEncoding]; [c commit]; [c waitUntilCompleted];
            ++all;
            const float *v = (const float *)to.contents;
            if (c.error) { ++wrong; printf("%lux%lu %s %lu samples, %s, %s: %s\n", z.w, z.h, f.name, n, df.name, ways[way], c.error.localizedDescription.UTF8String); continue; }
            if (way == 0) {      // the plain one: it has to have mixed colours, or nothing below means anything
                right = to;
                size_t mixed = 0; for (NSUInteger y = 1; y + 1 < z.h; ++y) for (NSUInteger x = 1; x + 1 < z.w; ++x) {
                    const float *a = v + (y * z.w + x) * 4, *l = a - 4, *g = a + 4;
                    mixed += (a[0] > l[0] + 0.02f && a[0] < g[0] - 0.02f) || (a[0] < l[0] - 0.02f && a[0] > g[0] + 0.02f); }
                if (mixed < z.h) { ++wrong; printf("%lux%lu %s %lu samples, %s: only %zu pixels between two colours\n", z.w, z.h, f.name, n, df.name, mixed); }
                continue;
            }
            const float *want = (const float *)right.contents; size_t off = 0, where = 0; float most = 0;
            for (size_t i = 0; i < z.w * z.h * 4; ++i) { const float gap = std::fabs(v[i] - want[i]); if (!(gap <= 0.006f)) { if (!off++) where = i / 4; if (!(gap <= most)) most = gap; } }
            if (off) { ++wrong; printf("%lux%lu %s %lu samples, %s, %s: %zu values off, the most %.3f, the first at %zu,%zu\n", z.w, z.h, f.name, n, df.name, ways[way], off, most, where % z.w, where / z.w); }
        }
    }
    printf("msaatest on %s: %d of %d wrong\n", d.name.UTF8String, wrong, all);
    return wrong != 0;
} }
